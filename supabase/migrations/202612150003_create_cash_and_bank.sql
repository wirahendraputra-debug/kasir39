-- Step 21: Kas dan Bank (cash_accounts, cash_transactions, cash_transaction_lines, cash_transfers + RPC atomik)

create table if not exists public.cash_accounts (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  name text not null check (length(trim(name)) > 0),
  kind text not null check (kind in ('kas', 'bank', 'digital')),
  account_id uuid not null references public.accounts(id) on delete restrict,
  bank_name text not null default '',
  account_number text not null default '',
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint cash_accounts_owner_account_unique unique (owner_id, account_id)
);

alter table public.cash_accounts enable row level security;

revoke all on table public.cash_accounts from anon, public, authenticated;
grant select, insert, update on table public.cash_accounts to authenticated;

drop policy if exists "cash_accounts_select_authenticated" on public.cash_accounts;
drop policy if exists "cash_accounts_insert_authenticated" on public.cash_accounts;
drop policy if exists "cash_accounts_update_authenticated" on public.cash_accounts;

create policy "cash_accounts_select_authenticated"
  on public.cash_accounts for select to authenticated using (auth.uid() = owner_id);
create policy "cash_accounts_insert_authenticated"
  on public.cash_accounts for insert to authenticated with check (auth.uid() = owner_id);
create policy "cash_accounts_update_authenticated"
  on public.cash_accounts for update to authenticated using (auth.uid() = owner_id) with check (auth.uid() = owner_id);

-- Trigger validasi cash_accounts.account_id harus anak postable dari 1110
create or replace function public.cash_accounts_validate()
returns trigger
language plpgsql
as $$
declare
  v_cash_header_id uuid;
  v_acc public.accounts%rowtype;
begin
  new.name := trim(coalesce(new.name, ''));
  if new.name = '' then
    raise exception 'Nama akun kas/bank wajib diisi.';
  end if;

  select id into v_cash_header_id
  from public.accounts
  where owner_id = new.owner_id and code = '1110';

  select * into v_acc
  from public.accounts
  where id = new.account_id;

  if not found or v_acc.owner_id <> new.owner_id then
    raise exception 'Akun COA untuk kas/bank tidak ditemukan.';
  end if;

  if not v_acc.is_active or v_acc.is_header then
    raise exception 'Akun COA kas/bank harus aktif dan bukan akun header.';
  end if;

  if v_cash_header_id is null or v_acc.parent_id is distinct from v_cash_header_id then
    raise exception 'Akun kas/bank harus merupakan anak dari "Kas dan Setara Kas" (1110).';
  end if;

  return new;
end;
$$;

drop trigger if exists trg_cash_accounts_validate on public.cash_accounts;
create trigger trg_cash_accounts_validate
  before insert or update on public.cash_accounts
  for each row
  execute function public.cash_accounts_validate();

create table if not exists public.cash_transactions (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  number text not null,
  type text not null check (type in ('masuk', 'keluar')),
  cash_account_id uuid not null references public.cash_accounts(id) on delete restrict,
  trx_date date not null,
  reference text not null default '',
  description text not null default '',
  total numeric(16, 2) not null check (total > 0),
  status text not null default 'active' check (status in ('active', 'void')),
  void_reason text not null default '',
  voided_at timestamptz,
  journal_id uuid references public.journals(id) on delete restrict,
  created_by uuid not null default auth.uid(),
  client_request_id uuid not null unique,
  created_at timestamptz not null default now(),
  constraint cash_transactions_owner_number_unique unique (owner_id, number)
);

create index if not exists cash_transactions_owner_date_idx
  on public.cash_transactions (owner_id, trx_date desc, created_at desc);

alter table public.cash_transactions enable row level security;
revoke all on table public.cash_transactions from anon, public, authenticated;
grant select on table public.cash_transactions to authenticated;

drop policy if exists "cash_transactions_select_authenticated" on public.cash_transactions;
create policy "cash_transactions_select_authenticated"
  on public.cash_transactions for select to authenticated using (auth.uid() = owner_id);

create table if not exists public.cash_transaction_lines (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  transaction_id uuid not null references public.cash_transactions(id) on delete restrict,
  account_id uuid not null references public.accounts(id) on delete restrict,
  amount numeric(16, 2) not null check (amount > 0),
  memo text not null default ''
);

create index if not exists cash_transaction_lines_trx_idx
  on public.cash_transaction_lines (transaction_id);

alter table public.cash_transaction_lines enable row level security;
revoke all on table public.cash_transaction_lines from anon, public, authenticated;
grant select on table public.cash_transaction_lines to authenticated;

drop policy if exists "cash_transaction_lines_select_authenticated" on public.cash_transaction_lines;
create policy "cash_transaction_lines_select_authenticated"
  on public.cash_transaction_lines for select to authenticated using (auth.uid() = owner_id);

create table if not exists public.cash_transfers (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid(),
  number text not null,
  from_cash_account_id uuid not null references public.cash_accounts(id) on delete restrict,
  to_cash_account_id uuid not null references public.cash_accounts(id) on delete restrict,
  amount numeric(16, 2) not null check (amount > 0),
  fee numeric(16, 2) not null default 0 check (fee >= 0),
  trx_date date not null,
  reference text not null default '',
  description text not null default '',
  status text not null default 'active' check (status in ('active', 'void')),
  void_reason text not null default '',
  voided_at timestamptz,
  journal_id uuid references public.journals(id) on delete restrict,
  created_by uuid not null default auth.uid(),
  client_request_id uuid not null unique,
  created_at timestamptz not null default now(),
  constraint cash_transfers_owner_number_unique unique (owner_id, number),
  constraint cash_transfers_diff_accounts_chk check (from_cash_account_id <> to_cash_account_id)
);

create index if not exists cash_transfers_owner_date_idx
  on public.cash_transfers (owner_id, trx_date desc, created_at desc);

alter table public.cash_transfers enable row level security;
revoke all on table public.cash_transfers from anon, public, authenticated;
grant select on table public.cash_transfers to authenticated;

drop policy if exists "cash_transfers_select_authenticated" on public.cash_transfers;
create policy "cash_transfers_select_authenticated"
  on public.cash_transfers for select to authenticated using (auth.uid() = owner_id);

-- Seed idempotent cash_accounts dari akun 1111, 1112, 1121, 1122, 1123
create or replace function public.seed_default_cash_accounts_for_owner(p_owner_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_row record;
  v_acc record;
begin
  if p_owner_id is null then
    return;
  end if;

  perform public.seed_default_coa_for_owner(p_owner_id);

  for v_row in
    select * from (
      values
        ('1111', 'kas'),
        ('1112', 'kas'),
        ('1121', 'bank'),
        ('1122', 'bank'),
        ('1123', 'digital')
    ) as t(code, kind)
  loop
    select id, name into v_acc
    from public.accounts
    where owner_id = p_owner_id and code = v_row.code and is_active = true and is_header = false;

    if found then
      insert into public.cash_accounts (owner_id, name, kind, account_id, bank_name, account_number, is_active)
      values (p_owner_id, v_acc.name, v_row.kind, v_acc.id, '', '', true)
      on conflict (owner_id, account_id) do nothing;
    end if;
  end loop;
end;
$$;

create or replace function public.ensure_cash_accounts_setup()
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  perform public.seed_default_cash_accounts_for_owner(v_user_id);
end;
$$;

revoke all on function public.seed_default_cash_accounts_for_owner(uuid) from public;
revoke all on function public.ensure_cash_accounts_setup() from public;
grant execute on function public.ensure_cash_accounts_setup() to authenticated;

do $$
declare
  v_user record;
begin
  for v_user in select id from auth.users
  loop
    perform public.seed_default_cash_accounts_for_owner(v_user.id);
  end loop;
end $$;

-- RPC Daftar Kas & Bank beserta saldo saat ini (dihitung dari jurnal)
create or replace function public.get_cash_accounts_with_balance()
returns table (
  id uuid,
  name text,
  kind text,
  account_id uuid,
  account_code text,
  account_name text,
  bank_name text,
  account_number text,
  is_active boolean,
  balance numeric(16, 2),
  created_at timestamptz
)
language plpgsql
security invoker
set search_path = public
as $$
declare
  v_user_id uuid;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  return query
  select
    ca.id,
    ca.name,
    ca.kind,
    ca.account_id,
    a.code as account_code,
    a.name as account_name,
    ca.bank_name,
    ca.account_number,
    ca.is_active,
    coalesce(sum(jl.debit - jl.credit), 0)::numeric(16, 2) as balance,
    ca.created_at
  from public.cash_accounts ca
  join public.accounts a on a.id = ca.account_id
  left join public.journal_lines jl on jl.account_id = ca.account_id and jl.owner_id = v_user_id
  where ca.owner_id = v_user_id
  group by ca.id, ca.name, ca.kind, ca.account_id, a.code, a.name, ca.bank_name, ca.account_number, ca.is_active, ca.created_at
  order by a.code asc, ca.name asc;
end;
$$;

revoke all on function public.get_cash_accounts_with_balance() from public, anon;
grant execute on function public.get_cash_accounts_with_balance() to authenticated;

-- RPC Tambah Akun Kas/Bank baru (otomatis membuat akun COA baru di bawah 1110)
create or replace function public.create_cash_account(
  p_name text,
  p_kind text,
  p_bank_name text default '',
  p_account_number text default ''
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_name text;
  v_header public.accounts%rowtype;
  v_next_num integer := 1124;
  v_code text;
  v_new_account_id uuid;
  v_new_cash_id uuid;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  v_name := trim(coalesce(p_name, ''));
  if v_name = '' then
    raise exception 'Nama akun kas/bank wajib diisi.';
  end if;

  if p_kind is null or p_kind not in ('kas', 'bank', 'digital') then
    raise exception 'Jenis akun harus kas, bank, atau digital.';
  end if;

  select * into v_header
  from public.accounts
  where owner_id = v_user_id and code = '1110' and is_header = true;

  if not found then
    raise exception 'Akun header 1110 (Kas dan Setara Kas) belum tersedia.';
  end if;

  perform pg_advisory_xact_lock(hashtext('create_cash_account_' || v_user_id::text));

  while exists (
    select 1 from public.accounts where owner_id = v_user_id and code = v_next_num::text
  ) loop
    v_next_num := v_next_num + 1;
  end loop;
  v_code := v_next_num::text;

  insert into public.accounts (
    owner_id, code, name, parent_id, account_type, report_section,
    normal_balance, is_header, is_active, is_system, description
  )
  values (
    v_user_id, v_code, v_name, v_header.id, 'aset', 'aset_lancar',
    'D', false, true, false,
    coalesce(nullif(trim(p_bank_name), ''), 'Akun kas/bank')
  )
  returning id into v_new_account_id;

  insert into public.cash_accounts (
    owner_id, name, kind, account_id, bank_name, account_number, is_active
  )
  values (
    v_user_id, v_name, p_kind, v_new_account_id,
    coalesce(trim(p_bank_name), ''), coalesce(trim(p_account_number), ''), true
  )
  returning id into v_new_cash_id;

  return jsonb_build_object(
    'id', v_new_cash_id,
    'account_id', v_new_account_id,
    'code', v_code,
    'name', v_name
  );
end;
$$;

revoke all on function public.create_cash_account(text, text, text, text) from public, anon;
grant execute on function public.create_cash_account(text, text, text, text) to authenticated;

-- RPC create_cash_transaction (atomik + post_journal)
create or replace function public.create_cash_transaction(
  p_client_request_id uuid,
  p_type text,
  p_cash_account_id uuid,
  p_trx_date date,
  p_reference text,
  p_description text,
  p_lines jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_existing public.cash_transactions%rowtype;
  v_cash_acc public.cash_accounts%rowtype;
  v_trx_date date;
  v_desc text;
  v_total numeric(16, 2) := 0;
  v_line jsonb;
  v_line_acc_id uuid;
  v_line_acc public.accounts%rowtype;
  v_line_amt numeric(16, 2);
  v_line_memo text;
  v_ym text;
  v_prefix text;
  v_seq integer;
  v_number text;
  v_trx_id uuid;
  v_journal_lines jsonb := '[]'::jsonb;
  v_journal_id uuid;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_client_request_id is null then
    raise exception 'Request ID wajib diisi.';
  end if;

  perform pg_advisory_xact_lock(hashtext(p_client_request_id::text));

  select * into v_existing
  from public.cash_transactions
  where client_request_id = p_client_request_id and owner_id = v_user_id;

  if found then
    return jsonb_build_object(
      'transaction_id', v_existing.id,
      'number', v_existing.number,
      'journal_id', v_existing.journal_id,
      'total', v_existing.total,
      'duplicate', true
    );
  end if;

  if p_type is null or p_type not in ('masuk', 'keluar') then
    raise exception 'Tipe transaksi kas harus masuk atau keluar.';
  end if;

  if p_cash_account_id is null then
    raise exception 'Akun kas/bank wajib dipilih.';
  end if;

  select * into v_cash_acc
  from public.cash_accounts
  where id = p_cash_account_id and owner_id = v_user_id;

  if not found or not v_cash_acc.is_active then
    raise exception 'Akun kas/bank tidak ditemukan atau sudah nonaktif.';
  end if;

  v_trx_date := coalesce(p_trx_date, (now() at time zone 'Asia/Makassar')::date);
  perform public.ensure_period(v_trx_date);

  v_desc := trim(coalesce(p_description, ''));
  if v_desc = '' then
    raise exception 'Deskripsi transaksi wajib diisi.';
  end if;

  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then
    raise exception 'Minimal harus ada 1 baris akun lawan.';
  end if;

  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    v_line_acc_id := (v_line ->> 'account_id')::uuid;
    v_line_amt := coalesce((v_line ->> 'amount')::numeric(16, 2), 0);
    v_line_memo := coalesce(trim(v_line ->> 'memo'), '');

    if v_line_acc_id is null then
      raise exception 'Akun lawan pada baris wajib dipilih.';
    end if;

    if v_line_acc_id = v_cash_acc.account_id then
      raise exception 'Akun lawan tidak boleh sama dengan akun kas/bank itu sendiri.';
    end if;

    select * into v_line_acc
    from public.accounts
    where id = v_line_acc_id and owner_id = v_user_id;

    if not found or not v_line_acc.is_active or v_line_acc.is_header or v_line_acc.system_key = 'current_earnings' then
      raise exception 'Akun lawan tidak valid, nonaktif, atau merupakan akun header.';
    end if;

    if v_line_amt <= 0 then
      raise exception 'Jumlah pada setiap baris harus lebih dari 0.';
    end if;

    v_total := v_total + v_line_amt;

    if p_type = 'masuk' then
      v_journal_lines := v_journal_lines || jsonb_build_object(
        'account_id', v_line_acc_id,
        'debit', 0,
        'credit', v_line_amt,
        'memo', v_line_memo
      );
    else
      v_journal_lines := v_journal_lines || jsonb_build_object(
        'account_id', v_line_acc_id,
        'debit', v_line_amt,
        'credit', 0,
        'memo', v_line_memo
      );
    end if;
  end loop;

  if p_type = 'masuk' then
    v_journal_lines := jsonb_build_array(
      jsonb_build_object(
        'account_id', v_cash_acc.account_id,
        'debit', v_total,
        'credit', 0,
        'memo', v_desc
      )
    ) || v_journal_lines;
  else
    v_journal_lines := v_journal_lines || jsonb_build_object(
      'account_id', v_cash_acc.account_id,
      'debit', 0,
      'credit', v_total,
      'memo', v_desc
    );
  end if;

  v_ym := to_char(v_trx_date, 'YYYYMM');
  v_prefix := (case when p_type = 'masuk' then 'KM-' else 'KK-' end) || v_ym || '-';
  perform pg_advisory_xact_lock(hashtext('cash_trx_no_' || v_user_id::text || '_' || v_prefix));

  select coalesce(max(substring(number from 11)::integer), 0) + 1
  into v_seq
  from public.cash_transactions
  where owner_id = v_user_id and number like v_prefix || '%';

  v_number := v_prefix || lpad(v_seq::text, 4, '0');

  insert into public.cash_transactions (
    owner_id, number, type, cash_account_id, trx_date, reference, description,
    total, status, created_by, client_request_id
  )
  values (
    v_user_id, v_number, p_type, p_cash_account_id, v_trx_date,
    coalesce(trim(p_reference), ''), v_desc,
    v_total, 'active', v_user_id, p_client_request_id
  )
  returning id into v_trx_id;

  for v_line in select * from jsonb_array_elements(p_lines)
  loop
    insert into public.cash_transaction_lines (owner_id, transaction_id, account_id, amount, memo)
    values (
      v_user_id,
      v_trx_id,
      (v_line ->> 'account_id')::uuid,
      (v_line ->> 'amount')::numeric(16, 2),
      coalesce(trim(v_line ->> 'memo'), '')
    );
  end loop;

  v_journal_id := public.post_journal(
    v_trx_date,
    format('%s (%s): %s', case when p_type = 'masuk' then 'Kas Masuk' else 'Kas Keluar' end, v_number, v_desc),
    case when p_type = 'masuk' then 'cash_in' else 'cash_out' end,
    v_trx_id::text,
    v_journal_lines,
    false,
    null
  );

  update public.cash_transactions
  set journal_id = v_journal_id
  where id = v_trx_id;

  return jsonb_build_object(
    'transaction_id', v_trx_id,
    'number', v_number,
    'journal_id', v_journal_id,
    'total', v_total,
    'duplicate', false
  );
end;
$$;

revoke all on function public.create_cash_transaction(uuid, text, uuid, date, text, text, jsonb) from public, anon;
grant execute on function public.create_cash_transaction(uuid, text, uuid, date, text, text, jsonb) to authenticated;

-- RPC create_cash_transfer (atomik + post_journal)
create or replace function public.create_cash_transfer(
  p_client_request_id uuid,
  p_from_cash_account_id uuid,
  p_to_cash_account_id uuid,
  p_amount numeric(16, 2),
  p_fee numeric(16, 2),
  p_trx_date date,
  p_reference text,
  p_description text
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_existing public.cash_transfers%rowtype;
  v_from_acc public.cash_accounts%rowtype;
  v_to_acc public.cash_accounts%rowtype;
  v_trx_date date;
  v_fee numeric(16, 2);
  v_fee_account_id uuid;
  v_desc text;
  v_ym text;
  v_prefix text;
  v_seq integer;
  v_number text;
  v_transfer_id uuid;
  v_journal_lines jsonb;
  v_journal_id uuid;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  if p_client_request_id is null then
    raise exception 'Request ID wajib diisi.';
  end if;

  perform pg_advisory_xact_lock(hashtext(p_client_request_id::text));

  select * into v_existing
  from public.cash_transfers
  where client_request_id = p_client_request_id and owner_id = v_user_id;

  if found then
    return jsonb_build_object(
      'transfer_id', v_existing.id,
      'number', v_existing.number,
      'journal_id', v_existing.journal_id,
      'duplicate', true
    );
  end if;

  if p_from_cash_account_id is null or p_to_cash_account_id is null then
    raise exception 'Akun asal dan tujuan wajib dipilih.';
  end if;

  if p_from_cash_account_id = p_to_cash_account_id then
    raise exception 'Akun asal dan akun tujuan transfer harus berbeda.';
  end if;

  select * into v_from_acc
  from public.cash_accounts
  where id = p_from_cash_account_id and owner_id = v_user_id;

  if not found or not v_from_acc.is_active then
    raise exception 'Akun asal tidak ditemukan atau sudah nonaktif.';
  end if;

  select * into v_to_acc
  from public.cash_accounts
  where id = p_to_cash_account_id and owner_id = v_user_id;

  if not found or not v_to_acc.is_active then
    raise exception 'Akun tujuan tidak ditemukan atau sudah nonaktif.';
  end if;

  if p_amount is null or p_amount <= 0 then
    raise exception 'Jumlah transfer harus lebih dari 0.';
  end if;

  v_fee := coalesce(p_fee, 0);
  if v_fee < 0 then
    raise exception 'Biaya admin tidak boleh negatif.';
  end if;

  v_trx_date := coalesce(p_trx_date, (now() at time zone 'Asia/Makassar')::date);
  perform public.ensure_period(v_trx_date);

  v_desc := coalesce(nullif(trim(p_description), ''), format('Transfer %s ke %s', v_from_acc.name, v_to_acc.name));

  v_journal_lines := jsonb_build_array(
    jsonb_build_object(
      'account_id', v_to_acc.account_id,
      'debit', p_amount,
      'credit', 0,
      'memo', v_desc
    )
  );

  if v_fee > 0 then
    v_fee_account_id := public.get_mapped_account('bank_fee');
    v_journal_lines := v_journal_lines || jsonb_build_object(
      'account_id', v_fee_account_id,
      'debit', v_fee,
      'credit', 0,
      'memo', 'Biaya admin transfer'
    );
  end if;

  v_journal_lines := v_journal_lines || jsonb_build_object(
    'account_id', v_from_acc.account_id,
    'debit', 0,
    'credit', p_amount + v_fee,
    'memo', v_desc
  );

  v_ym := to_char(v_trx_date, 'YYYYMM');
  v_prefix := 'TF-' || v_ym || '-';
  perform pg_advisory_xact_lock(hashtext('cash_tf_no_' || v_user_id::text || '_' || v_prefix));

  select coalesce(max(substring(number from 11)::integer), 0) + 1
  into v_seq
  from public.cash_transfers
  where owner_id = v_user_id and number like v_prefix || '%';

  v_number := v_prefix || lpad(v_seq::text, 4, '0');

  insert into public.cash_transfers (
    owner_id, number, from_cash_account_id, to_cash_account_id,
    amount, fee, trx_date, reference, description, status, created_by, client_request_id
  )
  values (
    v_user_id, v_number, p_from_cash_account_id, p_to_cash_account_id,
    p_amount, v_fee, v_trx_date, coalesce(trim(p_reference), ''), v_desc,
    'active', v_user_id, p_client_request_id
  )
  returning id into v_transfer_id;

  v_journal_id := public.post_journal(
    v_trx_date,
    format('Transfer (%s): %s', v_number, v_desc),
    'cash_transfer',
    v_transfer_id::text,
    v_journal_lines,
    false,
    null
  );

  update public.cash_transfers
  set journal_id = v_journal_id
  where id = v_transfer_id;

  return jsonb_build_object(
    'transfer_id', v_transfer_id,
    'number', v_number,
    'journal_id', v_journal_id,
    'duplicate', false
  );
end;
$$;

revoke all on function public.create_cash_transfer(uuid, uuid, uuid, numeric, numeric, date, text, text) from public, anon;
grant execute on function public.create_cash_transfer(uuid, uuid, uuid, numeric, numeric, date, text, text) to authenticated;

-- RPC void_cash_transaction
create or replace function public.void_cash_transaction(
  p_transaction_id uuid,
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
  v_trx public.cash_transactions%rowtype;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  v_reason := trim(coalesce(p_reason, ''));
  if v_reason = '' then
    raise exception 'Alasan pembatalan wajib diisi.';
  end if;

  select * into v_trx
  from public.cash_transactions
  where id = p_transaction_id and owner_id = v_user_id
  for update;

  if not found then
    raise exception 'Transaksi kas tidak ditemukan.';
  end if;

  if v_trx.status = 'void' then
    raise exception 'Transaksi % sudah dibatalkan sebelumnya.', v_trx.number;
  end if;

  if v_trx.journal_id is not null then
    perform public.reverse_journal(v_trx.journal_id, v_reason);
  end if;

  update public.cash_transactions
  set
    status = 'void',
    void_reason = v_reason,
    voided_at = now()
  where id = p_transaction_id;

  return jsonb_build_object('transaction_id', p_transaction_id, 'number', v_trx.number, 'status', 'void');
end;
$$;

revoke all on function public.void_cash_transaction(uuid, text) from public, anon;
grant execute on function public.void_cash_transaction(uuid, text) to authenticated;

-- RPC void_cash_transfer
create or replace function public.void_cash_transfer(
  p_transfer_id uuid,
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
  v_tf public.cash_transfers%rowtype;
begin
  v_user_id := auth.uid();
  if v_user_id is null then
    raise exception 'Anda harus login terlebih dahulu.';
  end if;

  v_reason := trim(coalesce(p_reason, ''));
  if v_reason = '' then
    raise exception 'Alasan pembatalan wajib diisi.';
  end if;

  select * into v_tf
  from public.cash_transfers
  where id = p_transfer_id and owner_id = v_user_id
  for update;

  if not found then
    raise exception 'Transfer kas/bank tidak ditemukan.';
  end if;

  if v_tf.status = 'void' then
    raise exception 'Transfer % sudah dibatalkan sebelumnya.', v_tf.number;
  end if;

  if v_tf.journal_id is not null then
    perform public.reverse_journal(v_tf.journal_id, v_reason);
  end if;

  update public.cash_transfers
  set
    status = 'void',
    void_reason = v_reason,
    voided_at = now()
  where id = p_transfer_id;

  return jsonb_build_object('transfer_id', p_transfer_id, 'number', v_tf.number, 'status', 'void');
end;
$$;

revoke all on function public.void_cash_transfer(uuid, text) from public, anon;
grant execute on function public.void_cash_transfer(uuid, text) to authenticated;

-- Tambahkan akses menu /kas-bank untuk role admin
update public.app_roles
set allowed_menus = array_append(allowed_menus, '/kas-bank')
where role_type = 'admin' and not ('/kas-bank' = any(allowed_menus));

