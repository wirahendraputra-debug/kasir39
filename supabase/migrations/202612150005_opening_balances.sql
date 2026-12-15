-- Step 21C: Saldo Awal (Opening Balances)

-- 1. Tambah kolom kind pada purchases ('barang' | 'saldo_awal')
alter table public.purchases
  add column if not exists kind text not null default 'barang';

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'purchases_kind_check'
      and conrelid = 'public.purchases'::regclass
  ) then
    alter table public.purchases
      add constraint purchases_kind_check
      check (kind in ('barang', 'saldo_awal'));
  end if;
end $$;

create index if not exists idx_purchases_owner_kind
  on public.purchases (owner_id, kind);

-- 2. RPC: Buat Hutang Awal (kind = 'saldo_awal')
create or replace function public.create_opening_payable(
  p_supplier_id uuid,
  p_invoice_no text,
  p_date date,
  p_due_date date,
  p_total numeric
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_id uuid;
  v_total numeric(14,2) := round(coalesce(p_total, 0), 2);
  v_has_active_ob boolean;
begin
  if v_user_id is null then
    raise exception 'Harus login terlebih dahulu.';
  end if;

  select exists (
    select 1
    from public.journals j
    where j.owner_id = v_user_id
      and j.source_type = 'opening_balance'
      and not exists (
        select 1 from public.journals r
        where r.reverses_journal_id = j.id
      )
  ) into v_has_active_ob;

  if v_has_active_ob then
    raise exception 'Saldo awal sudah diposting. Gunakan "Ganti Saldo Awal" untuk mengubah hutang awal.';
  end if;

  if p_supplier_id is null then
    raise exception 'Supplier wajib dipilih.';
  end if;

  if not exists (
    select 1 from public.suppliers s
    where s.id = p_supplier_id and s.owner_id = v_user_id
  ) then
    raise exception 'Supplier tidak ditemukan.';
  end if;

  if p_date is null or p_due_date is null then
    raise exception 'Tanggal faktur dan tanggal jatuh tempo wajib diisi.';
  end if;

  if p_due_date < p_date then
    raise exception 'Tanggal jatuh tempo tidak boleh lebih awal dari tanggal faktur.';
  end if;

  if v_total <= 0 then
    raise exception 'Total hutang awal harus lebih dari 0.';
  end if;

  insert into public.purchases (
    owner_id,
    supplier_id,
    date,
    due_date,
    supplier_invoice_no,
    supplier_tax_invoice_no,
    subtotal,
    discount_type,
    discount_value,
    discount_amount,
    ppn_mode,
    ppn_rate,
    dpp,
    ppn_amount,
    total,
    note,
    request_id,
    kind
  ) values (
    v_user_id,
    p_supplier_id,
    p_date,
    p_due_date,
    coalesce(nullif(trim(p_invoice_no), ''), ''),
    '',
    v_total,
    null,
    0,
    0,
    'tanpa',
    0,
    v_total,
    0,
    v_total,
    'Hutang Awal',
    'SALDO-AWAL-' || gen_random_uuid()::text,
    'saldo_awal'
  )
  returning id into v_id;

  return v_id;
end;
$$;

grant execute on function public.create_opening_payable(uuid, text, date, date, numeric) to authenticated;

-- 3. RPC: Hapus Hutang Awal (sebelum saldo awal diposting & belum ada pembayaran)
create or replace function public.delete_opening_payable(p_purchase_id uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_kind text;
  v_has_active_ob boolean;
  v_has_payment boolean;
begin
  if v_user_id is null then
    raise exception 'Harus login terlebih dahulu.';
  end if;

  select kind into v_kind
  from public.purchases
  where id = p_purchase_id and owner_id = v_user_id;

  if not found then
    raise exception 'Data hutang awal tidak ditemukan.';
  end if;

  if v_kind <> 'saldo_awal' then
    raise exception 'Hanya nota hutang awal yang dapat dihapus di sini.';
  end if;

  select exists (
    select 1
    from public.journals j
    where j.owner_id = v_user_id
      and j.source_type = 'opening_balance'
      and not exists (
        select 1 from public.journals r
        where r.reverses_journal_id = j.id
      )
  ) into v_has_active_ob;

  if v_has_active_ob then
    raise exception 'Saldo awal sudah diposting. Gunakan "Ganti Saldo Awal" untuk mengubah hutang awal.';
  end if;

  select exists (
    select 1
    from public.supplier_payment_allocations spa
    join public.supplier_payments sp on sp.id = spa.payment_id
    where spa.purchase_id = p_purchase_id
      and sp.status = 'active'
  ) into v_has_payment;

  if v_has_payment then
    raise exception 'Hutang awal ini sudah memiliki pembayaran aktif dan tidak dapat dihapus.';
  end if;

  delete from public.purchases
  where id = p_purchase_id and owner_id = v_user_id and kind = 'saldo_awal';
end;
$$;

grant execute on function public.delete_opening_payable(uuid) to authenticated;

-- 4. RPC: Ambil status lengkap untuk halaman Saldo Awal
create or replace function public.get_opening_balance_state()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_start_date date;
  v_active_journal jsonb := null;
  v_cash_accounts jsonb := '[]'::jsonb;
  v_opening_payables jsonb := '[]'::jsonb;
  v_other_accounts jsonb := '[]'::jsonb;
  v_inventory_total numeric(18,2) := 0;
  v_ap_total numeric(18,2) := 0;
  v_stock_product_count integer := 0;
  v_uninitialized_count integer := 0;
  v_inventory_initialized boolean := true;
  v_mappings_complete boolean := false;
  v_required_keys text[] := array[
    'sales', 'sales_return', 'sales_discount', 'cogs', 'inventory',
    'ap', 'ppn_input', 'ppn_output', 'stock_adjustment', 'stock_damage',
    'cash_over', 'cash_short', 'bank_fee', 'opening_balance_equity',
    'retained_earnings'
  ];
  v_valid_mapping_count integer := 0;
  v_inv_account jsonb := null;
  v_ap_account jsonb := null;
  v_obe_account jsonb := null;
begin
  if v_user_id is null then
    raise exception 'Harus login terlebih dahulu.';
  end if;

  select start_date into v_start_date
  from public.accounting_settings
  where owner_id = v_user_id;

  -- Cek kelengkapan pemetaan akun
  select count(*) into v_valid_mapping_count
  from public.account_mappings am
  join public.accounts a on a.id = am.account_id
  where am.owner_id = v_user_id
    and am.key = any(v_required_keys)
    and a.owner_id = v_user_id
    and a.is_active = true
    and a.is_header = false;

  v_mappings_complete := (v_valid_mapping_count = array_length(v_required_keys, 1));

  -- Akun pemetaan utama untuk ditampilkan di ringkasan
  select jsonb_build_object('id', a.id, 'code', a.code, 'name', a.name)
  into v_inv_account
  from public.account_mappings am
  join public.accounts a on a.id = am.account_id
  where am.owner_id = v_user_id and am.key = 'inventory';

  select jsonb_build_object('id', a.id, 'code', a.code, 'name', a.name)
  into v_ap_account
  from public.account_mappings am
  join public.accounts a on a.id = am.account_id
  where am.owner_id = v_user_id and am.key = 'ap';

  select jsonb_build_object('id', a.id, 'code', a.code, 'name', a.name)
  into v_obe_account
  from public.account_mappings am
  join public.accounts a on a.id = am.account_id
  where am.owner_id = v_user_id and am.key = 'opening_balance_equity';

  -- Cek jurnal saldo awal yang aktif (belum dibalik)
  select jsonb_build_object(
    'id', j.id,
    'number', j.number,
    'journal_date', j.journal_date,
    'period_id', j.period_id,
    'period_status', ap.status,
    'description', j.description,
    'created_at', j.created_at,
    'lines', (
      select coalesce(jsonb_agg(
        jsonb_build_object(
          'id', jl.id,
          'line_no', jl.line_no,
          'account_id', jl.account_id,
          'account_code', a.code,
          'account_name', a.name,
          'account_type', a.account_type,
          'debit', jl.debit,
          'credit', jl.credit,
          'memo', jl.memo
        ) order by jl.line_no
      ), '[]'::jsonb)
      from public.journal_lines jl
      join public.accounts a on a.id = jl.account_id
      where jl.journal_id = j.id
    )
  )
  into v_active_journal
  from public.journals j
  join public.accounting_periods ap on ap.id = j.period_id
  where j.owner_id = v_user_id
    and j.source_type = 'opening_balance'
    and not exists (
      select 1 from public.journals r
      where r.reverses_journal_id = j.id
    )
  order by j.created_at desc
  limit 1;

  -- Daftar kas & bank
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id', ca.id,
      'name', ca.name,
      'kind', ca.kind,
      'account_id', ca.account_id,
      'account_code', a.code,
      'account_name', a.name
    ) order by a.code
  ), '[]'::jsonb)
  into v_cash_accounts
  from public.cash_accounts ca
  join public.accounts a on a.id = ca.account_id
  where ca.owner_id = v_user_id
    and ca.is_active = true
    and a.is_active = true;

  -- Nilai persediaan & status inisialisasi
  select
    coalesce(sum(p.inventory_value), 0),
    count(*) filter (where p.stock <> 0),
    count(*) filter (
      where p.stock <> 0
        and not exists (
          select 1 from public.stock_movements sm
          where sm.product_id = p.id
        )
    )
  into v_inventory_total, v_stock_product_count, v_uninitialized_count
  from public.products p
  where p.owner_id = v_user_id;

  v_inventory_initialized := (v_stock_product_count = 0 or v_uninitialized_count = 0);

  -- Daftar hutang awal
  select
    coalesce(jsonb_agg(
      jsonb_build_object(
        'id', pu.id,
        'supplier_id', pu.supplier_id,
        'supplier_name', coalesce(s.name, '-'),
        'supplier_invoice_no', pu.supplier_invoice_no,
        'date', pu.date,
        'due_date', pu.due_date,
        'total', pu.total
      ) order by pu.due_date asc, pu.created_at asc
    ), '[]'::jsonb),
    coalesce(sum(pu.total), 0)
  into v_opening_payables, v_ap_total
  from public.purchases pu
  left join public.suppliers s on s.id = pu.supplier_id
  where pu.owner_id = v_user_id
    and pu.kind = 'saldo_awal';

  -- Akun neraca lain yang postable
  select coalesce(jsonb_agg(
    jsonb_build_object(
      'id', a.id,
      'code', a.code,
      'name', a.name,
      'account_type', a.account_type,
      'report_section', a.report_section,
      'normal_balance', a.normal_balance
    ) order by a.code
  ), '[]'::jsonb)
  into v_other_accounts
  from public.accounts a
  where a.owner_id = v_user_id
    and a.is_active = true
    and a.is_header = false
    and a.account_type in ('aset', 'kewajiban', 'ekuitas')
    and coalesce(a.system_key, '') <> 'current_earnings'
    and a.id not in (
      select ca.account_id from public.cash_accounts ca
      where ca.owner_id = v_user_id
    )
    and a.id not in (
      select am.account_id from public.account_mappings am
      where am.owner_id = v_user_id
        and am.key in ('inventory', 'ap', 'opening_balance_equity')
    );

  return jsonb_build_object(
    'start_date', v_start_date,
    'mappings_complete', v_mappings_complete,
    'inventory_initialized', v_inventory_initialized,
    'stock_product_count', v_stock_product_count,
    'uninitialized_count', v_uninitialized_count,
    'inventory_total', v_inventory_total,
    'ap_total', v_ap_total,
    'mapped_accounts', jsonb_build_object(
      'inventory', v_inv_account,
      'ap', v_ap_account,
      'opening_balance_equity', v_obe_account
    ),
    'cash_accounts', v_cash_accounts,
    'opening_payables', v_opening_payables,
    'other_accounts', v_other_accounts,
    'active_journal', v_active_journal
  );
end;
$$;

grant execute on function public.get_opening_balance_state() to authenticated;

-- 5. Internal helper: validasi & posting jurnal saldo awal
create or replace function public._internal_post_opening_balance(
  p_user_id uuid,
  p_cash_entries jsonb,
  p_other_entries jsonb
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_start_date date;
  v_has_active_ob boolean;
  v_required_keys text[] := array[
    'sales', 'sales_return', 'sales_discount', 'cogs', 'inventory',
    'ap', 'ppn_input', 'ppn_output', 'stock_adjustment', 'stock_damage',
    'cash_over', 'cash_short', 'bank_fee', 'opening_balance_equity',
    'retained_earnings'
  ];
  v_valid_mapping_count integer;
  v_uninitialized_count integer;
  v_inv_acc_id uuid;
  v_ap_acc_id uuid;
  v_obe_acc_id uuid;
  v_inventory_total numeric(18,2);
  v_ap_total numeric(18,2);
  v_lines jsonb := '[]'::jsonb;
  v_entry jsonb;
  v_cash_acc record;
  v_other_acc record;
  v_amount numeric(16,2);
  v_debit numeric(16,2);
  v_credit numeric(16,2);
  v_total_debit numeric(18,2) := 0;
  v_total_credit numeric(18,2) := 0;
  v_diff numeric(18,2);
  v_journal_id uuid;
begin
  select start_date into v_start_date
  from public.accounting_settings
  where owner_id = p_user_id;

  if v_start_date is null then
    raise exception 'Tanggal mulai pembukuan belum diisi di Pengaturan Akuntansi.';
  end if;

  select exists (
    select 1
    from public.journals j
    where j.owner_id = p_user_id
      and j.source_type = 'opening_balance'
      and not exists (
        select 1 from public.journals r
        where r.reverses_journal_id = j.id
      )
  ) into v_has_active_ob;

  if v_has_active_ob then
    raise exception 'Saldo awal sudah diposting. Gunakan "Ganti Saldo Awal" untuk memperbarui.';
  end if;

  select count(*) into v_valid_mapping_count
  from public.account_mappings am
  join public.accounts a on a.id = am.account_id
  where am.owner_id = p_user_id
    and am.key = any(v_required_keys)
    and a.owner_id = p_user_id
    and a.is_active = true
    and a.is_header = false;

  if v_valid_mapping_count < array_length(v_required_keys, 1) then
    raise exception 'Pemetaan akun di Pengaturan Akuntansi belum lengkap.';
  end if;

  select count(*) into v_uninitialized_count
  from public.products p
  where p.owner_id = p_user_id
    and p.stock <> 0
    and not exists (
      select 1 from public.stock_movements sm
      where sm.product_id = p.id
    );

  if v_uninitialized_count > 0 then
    raise exception 'Nilai persediaan belum diinisialisasi. Klik "Inisialisasi Nilai Persediaan" terlebih dahulu.';
  end if;

  v_inv_acc_id := public.get_mapped_account('inventory');
  v_ap_acc_id := public.get_mapped_account('ap');
  v_obe_acc_id := public.get_mapped_account('opening_balance_equity');

  -- 1) Kas dan Bank
  for v_entry in
    select value from jsonb_array_elements(coalesce(p_cash_entries, '[]'::jsonb))
  loop
    v_amount := round(coalesce((v_entry->>'amount')::numeric, 0), 2);
    if v_amount < 0 then
      raise exception 'Saldo awal kas/bank tidak boleh negatif.';
    end if;
    if v_amount > 0 then
      select ca.id, ca.name, ca.account_id
      into v_cash_acc
      from public.cash_accounts ca
      where ca.id = (v_entry->>'cash_account_id')::uuid
        and ca.owner_id = p_user_id
        and ca.is_active = true;

      if not found then
        raise exception 'Akun kas/bank tidak ditemukan atau tidak aktif.';
      end if;

      v_lines := v_lines || jsonb_build_array(jsonb_build_object(
        'account_id', v_cash_acc.account_id,
        'debit', v_amount,
        'credit', 0,
        'memo', 'Saldo awal ' || v_cash_acc.name
      ));
      v_total_debit := v_total_debit + v_amount;
    end if;
  end loop;

  -- 2) Persediaan Barang Dagang (otomatis dari products.inventory_value)
  select coalesce(sum(inventory_value), 0)
  into v_inventory_total
  from public.products
  where owner_id = p_user_id;

  v_inventory_total := round(v_inventory_total, 2);
  if v_inventory_total > 0 then
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'account_id', v_inv_acc_id,
      'debit', v_inventory_total,
      'credit', 0,
      'memo', 'Saldo awal persediaan barang dagang'
    ));
    v_total_debit := v_total_debit + v_inventory_total;
  elsif v_inventory_total < 0 then
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'account_id', v_inv_acc_id,
      'debit', 0,
      'credit', abs(v_inventory_total),
      'memo', 'Saldo awal persediaan barang dagang'
    ));
    v_total_credit := v_total_credit + abs(v_inventory_total);
  end if;

  -- 3) Hutang Usaha (otomatis dari purchases kind = 'saldo_awal')
  select coalesce(sum(total), 0)
  into v_ap_total
  from public.purchases
  where owner_id = p_user_id
    and kind = 'saldo_awal';

  v_ap_total := round(v_ap_total, 2);
  if v_ap_total > 0 then
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'account_id', v_ap_acc_id,
      'debit', 0,
      'credit', v_ap_total,
      'memo', 'Saldo awal hutang usaha'
    ));
    v_total_credit := v_total_credit + v_ap_total;
  end if;

  -- 4) Akun Neraca Lain
  for v_entry in
    select value from jsonb_array_elements(coalesce(p_other_entries, '[]'::jsonb))
  loop
    v_debit := round(coalesce((v_entry->>'debit')::numeric, 0), 2);
    v_credit := round(coalesce((v_entry->>'credit')::numeric, 0), 2);

    if v_debit < 0 or v_credit < 0 then
      raise exception 'Nilai debit/kredit tidak boleh negatif.';
    end if;

    if v_debit > 0 and v_credit > 0 then
      raise exception 'Satu akun hanya boleh diisi debit atau kredit saja pada saldo awal.';
    end if;

    if v_debit > 0 or v_credit > 0 then
      select a.id, a.name, a.account_type, a.is_header, a.is_active, a.system_key
      into v_other_acc
      from public.accounts a
      where a.id = (v_entry->>'account_id')::uuid
        and a.owner_id = p_user_id;

      if not found or not v_other_acc.is_active or v_other_acc.is_header then
        raise exception 'Akun neraca tidak valid atau tidak aktif.';
      end if;

      if v_other_acc.account_type not in ('aset', 'kewajiban', 'ekuitas') then
        raise exception 'Hanya akun neraca (aset, kewajiban, ekuitas) yang dapat diisi di saldo awal.';
      end if;

      if coalesce(v_other_acc.system_key, '') = 'current_earnings'
         or v_other_acc.id in (v_inv_acc_id, v_ap_acc_id, v_obe_acc_id)
         or exists (
           select 1 from public.cash_accounts ca
           where ca.owner_id = p_user_id and ca.account_id = v_other_acc.id
         ) then
        raise exception 'Akun % dihitung otomatis dan tidak diisi di daftar akun lain.', v_other_acc.name;
      end if;

      v_lines := v_lines || jsonb_build_array(jsonb_build_object(
        'account_id', v_other_acc.id,
        'debit', v_debit,
        'credit', v_credit,
        'memo', 'Saldo awal ' || v_other_acc.name
      ));
      v_total_debit := v_total_debit + v_debit;
      v_total_credit := v_total_credit + v_credit;
    end if;
  end loop;

  if jsonb_array_length(v_lines) = 0 then
    raise exception 'Minimal harus ada satu nilai saldo awal yang diisi.';
  end if;

  -- 5) Selisih otomatis masuk ke Ekuitas Saldo Awal
  v_diff := round(v_total_debit - v_total_credit, 2);
  if v_diff > 0 then
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'account_id', v_obe_acc_id,
      'debit', 0,
      'credit', v_diff,
      'memo', 'Ekuitas saldo awal (penyeimbang)'
    ));
  elsif v_diff < 0 then
    v_lines := v_lines || jsonb_build_array(jsonb_build_object(
      'account_id', v_obe_acc_id,
      'debit', abs(v_diff),
      'credit', 0,
      'memo', 'Ekuitas saldo awal (penyeimbang)'
    ));
  end if;

  if jsonb_array_length(v_lines) < 2 then
    raise exception 'Jurnal saldo awal membutuhkan minimal 2 baris (debit dan kredit seimbang).';
  end if;

  v_journal_id := public.post_journal(
    v_start_date,
    'Saldo Awal Pembukuan',
    'opening_balance',
    'OPENING-' || gen_random_uuid()::text,
    v_lines,
    false,
    null
  );

  return v_journal_id;
end;
$$;

revoke all on function public._internal_post_opening_balance(uuid, jsonb, jsonb) from public, anon, authenticated;

-- 6. RPC: Posting Saldo Awal
create or replace function public.post_opening_balance(
  p_cash_entries jsonb default '[]'::jsonb,
  p_other_entries jsonb default '[]'::jsonb
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
begin
  if v_user_id is null then
    raise exception 'Harus login terlebih dahulu.';
  end if;

  return public._internal_post_opening_balance(v_user_id, p_cash_entries, p_other_entries);
end;
$$;

grant execute on function public.post_opening_balance(jsonb, jsonb) to authenticated;

-- 7. RPC: Ganti Saldo Awal (balik jurnal lama + posting ulang atomik)
create or replace function public.replace_opening_balance(
  p_reason text,
  p_cash_entries jsonb default '[]'::jsonb,
  p_other_entries jsonb default '[]'::jsonb
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid := auth.uid();
  v_old_journal_id uuid;
  v_period_status text;
begin
  if v_user_id is null then
    raise exception 'Harus login terlebih dahulu.';
  end if;

  if trim(coalesce(p_reason, '')) = '' then
    raise exception 'Alasan penggantian saldo awal wajib diisi.';
  end if;

  select j.id, ap.status
  into v_old_journal_id, v_period_status
  from public.journals j
  join public.accounting_periods ap on ap.id = j.period_id
  where j.owner_id = v_user_id
    and j.source_type = 'opening_balance'
    and not exists (
      select 1 from public.journals r
      where r.reverses_journal_id = j.id
    )
  order by j.created_at desc
  limit 1;

  if v_old_journal_id is null then
    raise exception 'Belum ada saldo awal aktif yang dapat diganti.';
  end if;

  if v_period_status <> 'open' then
    raise exception 'Periode saldo awal sudah ditutup. Saldo awal tidak dapat diganti.';
  end if;

  perform public.reverse_journal(v_old_journal_id, trim(p_reason));

  return public._internal_post_opening_balance(v_user_id, p_cash_entries, p_other_entries);
end;
$$;

grant execute on function public.replace_opening_balance(text, jsonb, jsonb) to authenticated;

-- 8. Tambahkan rute /saldo-awal ke role Admin yang sudah ada
update public.app_roles
set allowed_menus = array_append(allowed_menus, '/saldo-awal')
where role_type = 'admin'
  and not ('/saldo-awal' = any(allowed_menus));

