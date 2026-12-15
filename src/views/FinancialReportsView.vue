<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { downloadCsvFile } from '@/utils/csv'

type ReportTab = 'neraca_saldo' | 'laba_rugi' | 'neraca' | 'arus_kas'

interface TrialBalanceRow {
  account_id: string
  code: string
  name: string
  account_type: string
  report_section: string
  normal_balance: 'D' | 'K'
  opening_balance: number
  opening_debit: number
  opening_credit: number
  mutation_debit: number
  mutation_credit: number
  closing_balance: number
  closing_debit: number
  closing_credit: number
}

interface TrialBalanceResult {
  from: string
  to: string
  rows: TrialBalanceRow[]
  totals: {
    opening_debit: number
    opening_credit: number
    mutation_debit: number
    mutation_credit: number
    closing_debit: number
    closing_credit: number
  }
}

interface IncomeStatementRow {
  account_id: string
  code: string
  name: string
  amount: number
  compare_amount: number
}

interface IncomeStatementResult {
  from: string
  to: string
  has_compare: boolean
  compare_from: string | null
  compare_to: string | null
  sales_accounts: IncomeStatementRow[]
  net_sales: number
  compare_net_sales: number
  cogs_accounts: IncomeStatementRow[]
  total_cogs: number
  compare_total_cogs: number
  gross_profit: number
  compare_gross_profit: number
  operating_expense_accounts: IncomeStatementRow[]
  total_operating_expenses: number
  compare_total_operating_expenses: number
  operating_profit: number
  compare_operating_profit: number
  other_income_accounts: IncomeStatementRow[]
  total_other_income: number
  compare_total_other_income: number
  other_expense_accounts: IncomeStatementRow[]
  total_other_expense: number
  compare_total_other_expense: number
  profit_before_tax: number
  compare_profit_before_tax: number
  tax_accounts: IncomeStatementRow[]
  total_tax: number
  compare_total_tax: number
  net_profit: number
  compare_net_profit: number
}

interface BalanceSheetRow {
  account_id: string
  code: string
  name: string
  amount: number
}

interface BalanceSheetResult {
  as_of: string
  current_assets: BalanceSheetRow[]
  total_current_assets: number
  fixed_assets: BalanceSheetRow[]
  total_fixed_assets: number
  total_assets: number
  short_term_liabilities: BalanceSheetRow[]
  total_short_term_liabilities: number
  long_term_liabilities: BalanceSheetRow[]
  total_long_term_liabilities: number
  total_liabilities: number
  equity_accounts: BalanceSheetRow[]
  current_earnings: number
  total_equity: number
  total_liabilities_and_equity: number
  diff: number
}

interface CashFlowGroup {
  source_type: string
  inflow: number
  outflow: number
  net: number
}

interface CashFlowResult {
  from: string
  to: string
  opening_balance: number
  groups: CashFlowGroup[]
  total_inflow: number
  total_outflow: number
  net_change: number
  closing_balance: number
  cash_accounts_total: number
  diff: number
}

const SOURCE_LABELS: Record<string, string> = {
  opening_balance: 'Saldo Awal Kas/Bank',
  sale: 'Penjualan',
  cash_in: 'Kas Masuk',
  supplier_payment: 'Pembayaran Hutang',
  cash_out: 'Kas Keluar / Biaya Admin Transfer',
  manual: 'Jurnal Manual',
  reversal: 'Pembalikan Jurnal',
}

const router = useRouter()
const { showToast } = useToast()

function getMakassarToday(): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Makassar',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(new Date())
}

const today = getMakassarToday()
const activeTab = ref<ReportTab>('laba_rugi')
const dateFrom = ref(`${today.slice(0, 7)}-01`)
const dateTo = ref(today)
const asOfDate = ref(today)
const showCompare = ref(false)
const showPercent = ref(true)
const selectedRowIndex = ref(-1)
const dateFromInput = ref<HTMLInputElement | null>(null)
const asOfInput = ref<HTMLInputElement | null>(null)

const loading = ref(false)
const trialBalance = ref<TrialBalanceResult | null>(null)
const incomeStatement = ref<IncomeStatementResult | null>(null)
const balanceSheet = ref<BalanceSheetResult | null>(null)
const cashFlow = ref<CashFlowResult | null>(null)

function formatRupiah(value: number): string {
  const num = Math.round((Number(value) || 0) * 100) / 100
  const abs = Math.abs(num)
  const formatted = new Intl.NumberFormat('id-ID', {
    minimumFractionDigits: abs % 1 !== 0 ? 2 : 0,
    maximumFractionDigits: 2,
  }).format(abs)
  if (num < 0) return `(Rp ${formatted})`
  return `Rp ${formatted}`
}

function formatPct(value: number, base: number): string {
  if (!base || Math.abs(base) < 0.01) return '-'
  const pct = (Number(value || 0) / Number(base)) * 100
  return `${pct.toFixed(1)}%`
}

function shiftMonth(delta: number) {
  if (activeTab.value === 'neraca') {
    const [y, m] = asOfDate.value.split('-').map(Number)
    const endOfTarget = new Date(y, (m || 1) - 1 + delta + 1, 0)
    const yy = endOfTarget.getFullYear()
    const mm = String(endOfTarget.getMonth() + 1).padStart(2, '0')
    const dd = String(endOfTarget.getDate()).padStart(2, '0')
    asOfDate.value = `${yy}-${mm}-${dd}`
    return
  }

  const [y, m] = dateFrom.value.split('-').map(Number)
  const start = new Date(y, (m || 1) - 1 + delta, 1)
  const end = new Date(start.getFullYear(), start.getMonth() + 1, 0)
  dateFrom.value = `${start.getFullYear()}-${String(start.getMonth() + 1).padStart(2, '0')}-01`
  dateTo.value = `${end.getFullYear()}-${String(end.getMonth() + 1).padStart(2, '0')}-${String(end.getDate()).padStart(2, '0')}`
}

function setPresetMonth() {
  const t = getMakassarToday()
  dateFrom.value = `${t.slice(0, 7)}-01`
  dateTo.value = t
  asOfDate.value = t
}

function setPresetYear() {
  const t = getMakassarToday()
  dateFrom.value = `${t.slice(0, 4)}-01-01`
  dateTo.value = t
  asOfDate.value = t
}

function getPreviousPeriod(fromStr: string, toStr: string): { from: string; to: string } {
  const [fy, fm, fd] = fromStr.split('-').map(Number)
  const [ty, tm, td] = toStr.split('-').map(Number)
  const fromDt = new Date(fy, (fm || 1) - 1, fd || 1)
  const toDt = new Date(ty, (tm || 1) - 1, td || 1)

  if (fd === 1 && td === new Date(ty, tm || 1, 0).getDate()) {
    const prevStart = new Date(fy, (fm || 1) - 2, 1)
    const prevEnd = new Date(prevStart.getFullYear(), prevStart.getMonth() + 1, 0)
    return {
      from: `${prevStart.getFullYear()}-${String(prevStart.getMonth() + 1).padStart(2, '0')}-01`,
      to: `${prevEnd.getFullYear()}-${String(prevEnd.getMonth() + 1).padStart(2, '0')}-${String(prevEnd.getDate()).padStart(2, '0')}`,
    }
  }

  const diffDays = Math.max(1, Math.round((toDt.getTime() - fromDt.getTime()) / 86400000) + 1)
  const prevEnd = new Date(fromDt.getTime() - 86400000)
  const prevStart = new Date(prevEnd.getTime() - (diffDays - 1) * 86400000)
  const fmt = (d: Date) =>
    `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`
  return { from: fmt(prevStart), to: fmt(prevEnd) }
}

async function fetchReport() {
  loading.value = true
  selectedRowIndex.value = -1
  try {
    if (activeTab.value === 'neraca_saldo') {
      const { data, error } = await supabase.rpc('get_trial_balance', {
        p_from: dateFrom.value,
        p_to: dateTo.value,
      })
      if (error) {
        showToast(error.message || 'Gagal memuat Neraca Saldo.', 'error')
        return
      }
      trialBalance.value = data as TrialBalanceResult
    } else if (activeTab.value === 'laba_rugi') {
      const cmp = showCompare.value ? getPreviousPeriod(dateFrom.value, dateTo.value) : null
      const { data, error } = await supabase.rpc('get_income_statement', {
        p_from: dateFrom.value,
        p_to: dateTo.value,
        p_compare_from: cmp?.from ?? null,
        p_compare_to: cmp?.to ?? null,
      })
      if (error) {
        showToast(error.message || 'Gagal memuat Laba Rugi.', 'error')
        return
      }
      incomeStatement.value = data as IncomeStatementResult
    } else if (activeTab.value === 'neraca') {
      const { data, error } = await supabase.rpc('get_balance_sheet', {
        p_as_of: asOfDate.value,
      })
      if (error) {
        showToast(error.message || 'Gagal memuat Neraca.', 'error')
        return
      }
      balanceSheet.value = data as BalanceSheetResult
    } else if (activeTab.value === 'arus_kas') {
      const { data, error } = await supabase.rpc('get_cash_flow_statement', {
        p_from: dateFrom.value,
        p_to: dateTo.value,
      })
      if (error) {
        showToast(error.message || 'Gagal memuat Arus Kas.', 'error')
        return
      }
      cashFlow.value = data as CashFlowResult
    }
  } finally {
    loading.value = false
  }
}

// Daftar account_id berurutan pada tab aktif untuk navigasi panah atas/bawah & Enter ke Buku Besar
const clickableAccountIds = computed<string[]>(() => {
  if (activeTab.value === 'neraca_saldo' && trialBalance.value) {
    return trialBalance.value.rows.map((r) => r.account_id)
  }
  if (activeTab.value === 'laba_rugi' && incomeStatement.value) {
    const inc = incomeStatement.value
    return [
      ...inc.sales_accounts,
      ...inc.cogs_accounts,
      ...inc.operating_expense_accounts,
      ...inc.other_income_accounts,
      ...inc.other_expense_accounts,
      ...inc.tax_accounts,
    ].map((r) => r.account_id)
  }
  if (activeTab.value === 'neraca' && balanceSheet.value) {
    const bs = balanceSheet.value
    return [
      ...bs.current_assets,
      ...bs.fixed_assets,
      ...bs.short_term_liabilities,
      ...bs.long_term_liabilities,
      ...bs.equity_accounts,
    ].map((r) => r.account_id)
  }
  return []
})

function openAccountLedger(accountId: string) {
  if (!accountId) return
  const from = activeTab.value === 'neraca' ? `${asOfDate.value.slice(0, 4)}-01-01` : dateFrom.value
  const to = activeTab.value === 'neraca' ? asOfDate.value : dateTo.value
  void router.push({
    path: '/buku-besar',
    query: { account_id: accountId, from, to },
  })
}

function handleExportCsv() {
  if (activeTab.value === 'neraca_saldo' && trialBalance.value) {
    downloadCsvFile(`neraca-saldo-${trialBalance.value.from}-${trialBalance.value.to}.csv`, [
      ['Kode', 'Nama Akun', 'Normal', 'Saldo Awal', 'Mutasi Debit', 'Mutasi Kredit', 'Saldo Akhir'],
      ...trialBalance.value.rows.map((r) => [
        r.code,
        r.name,
        r.normal_balance,
        r.opening_balance,
        r.mutation_debit,
        r.mutation_credit,
        r.closing_balance,
      ]),
    ])
  } else if (activeTab.value === 'laba_rugi' && incomeStatement.value) {
    const inc = incomeStatement.value
    const rows: (string | number)[][] = [
      ['Bagian', 'Kode', 'Nama Akun', 'Periode Ini', 'Periode Sebelumnya'],
    ]
    const pushSection = (section: string, list: IncomeStatementRow[]) => {
      for (const r of list) {
        rows.push([section, r.code, r.name, r.amount, r.compare_amount])
      }
    }
    pushSection('Penjualan', inc.sales_accounts)
    rows.push(['Ringkasan', '', 'Penjualan Bersih', inc.net_sales, inc.compare_net_sales])
    pushSection('HPP', inc.cogs_accounts)
    rows.push(['Ringkasan', '', 'Laba Kotor', inc.gross_profit, inc.compare_gross_profit])
    pushSection('Beban Operasional', inc.operating_expense_accounts)
    rows.push(['Ringkasan', '', 'Laba Usaha', inc.operating_profit, inc.compare_operating_profit])
    pushSection('Pendapatan Lain-lain', inc.other_income_accounts)
    pushSection('Beban Lain-lain', inc.other_expense_accounts)
    rows.push(['Ringkasan', '', 'Laba Sebelum Pajak', inc.profit_before_tax, inc.compare_profit_before_tax])
    pushSection('Pajak Penghasilan Final', inc.tax_accounts)
    rows.push(['Ringkasan', '', 'Laba (Rugi) Bersih', inc.net_profit, inc.compare_net_profit])

    downloadCsvFile(`laba-rugi-${inc.from}-${inc.to}.csv`, rows)
  } else if (activeTab.value === 'neraca' && balanceSheet.value) {
    const bs = balanceSheet.value
    const rows: (string | number)[][] = [['Bagian', 'Kode', 'Nama Akun', 'Saldo']]
    for (const r of bs.current_assets) rows.push(['Aset Lancar', r.code, r.name, r.amount])
    for (const r of bs.fixed_assets) rows.push(['Aset Tetap', r.code, r.name, r.amount])
    rows.push(['Total', '', 'Total Aset', bs.total_assets])
    for (const r of bs.short_term_liabilities) rows.push(['Kewajiban Pendek', r.code, r.name, r.amount])
    for (const r of bs.long_term_liabilities) rows.push(['Kewajiban Panjang', r.code, r.name, r.amount])
    rows.push(['Total', '', 'Total Kewajiban', bs.total_liabilities])
    for (const r of bs.equity_accounts) rows.push(['Ekuitas', r.code, r.name, r.amount])
    rows.push(['Ekuitas', '', 'Laba (Rugi) Berjalan', bs.current_earnings])
    rows.push(['Total', '', 'Total Kewajiban + Ekuitas', bs.total_liabilities_and_equity])

    downloadCsvFile(`neraca-${bs.as_of}.csv`, rows)
  } else if (activeTab.value === 'arus_kas' && cashFlow.value) {
    const cf = cashFlow.value
    const rows: (string | number)[][] = [
      ['Sumber', 'Penerimaan', 'Pengeluaran', 'Arus Bersih'],
      ['Saldo Awal Kas & Bank', '', '', cf.opening_balance],
      ...cf.groups.map((g) => [
        SOURCE_LABELS[g.source_type] || g.source_type,
        g.inflow,
        g.outflow,
        g.net,
      ]),
      ['Saldo Akhir Kas & Bank', cf.total_inflow, cf.total_outflow, cf.closing_balance],
    ]
    downloadCsvFile(`arus-kas-${cf.from}-${cf.to}.csv`, rows)
  }
}

function handlePrint() {
  window.print()
}

watch([activeTab, dateFrom, dateTo, asOfDate, showCompare], () => {
  void fetchReport()
})

useKeyboardShortcuts(
  [
    {
      key: 'F4',
      label: 'Ubah Periode',
      handler: () => {
        if (activeTab.value === 'neraca') asOfInput.value?.focus()
        else dateFromInput.value?.focus()
      },
    },
    {
      key: '[',
      label: 'Bulan Sebelumnya',
      handler: () => shiftMonth(-1),
    },
    {
      key: ']',
      label: 'Bulan Berikutnya',
      handler: () => shiftMonth(1),
    },
    {
      key: 'ArrowDown',
      label: 'Baris Berikutnya',
      handler: () => {
        const len = clickableAccountIds.value.length
        if (len === 0) return
        selectedRowIndex.value = Math.min(len - 1, selectedRowIndex.value + 1)
      },
    },
    {
      key: 'ArrowUp',
      label: 'Baris Sebelumnya',
      handler: () => {
        const len = clickableAccountIds.value.length
        if (len === 0) return
        selectedRowIndex.value = Math.max(0, selectedRowIndex.value - 1)
      },
    },
    {
      key: 'Enter',
      label: 'Buka Buku Besar',
      handler: () => {
        const id = clickableAccountIds.value[selectedRowIndex.value]
        if (id) openAccountLedger(id)
      },
    },
  ],
  [
    { keys: '[ / ]', label: 'Bulan Sebelumnya/Berikutnya' },
    { keys: 'F4', label: 'Fokus Tanggal' },
    { keys: '↑ / ↓', label: 'Pilih Akun' },
    { keys: 'Enter', label: 'Buka Buku Besar' },
  ]
)

onMounted(fetchReport)
</script>

<template>
  <div class="space-y-4">
    <!-- Header & Aksi -->
    <div class="flex flex-wrap items-start justify-between gap-3 print:hidden">
      <div>
        <h1 class="text-xl font-bold text-slate-900">Laporan Keuangan</h1>
        <p class="text-sm text-slate-500">
          Klik atau tekan Enter pada baris akun untuk membuka Buku Besar pada rentang tanggal yang sama.
        </p>
      </div>
      <div class="flex flex-wrap items-center gap-2">
        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-3 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50"
          @click="handleExportCsv"
        >
          Export CSV
        </button>
        <button
          type="button"
          class="rounded-md bg-slate-800 px-3 py-2 text-xs font-semibold text-white hover:bg-slate-900"
          @click="handlePrint"
        >
          Cetak A4
        </button>
      </div>
    </div>

    <!-- Tab & Pemilih Periode -->
    <div class="rounded-lg border border-slate-200 bg-white p-3 space-y-3 print:hidden">
      <div class="flex flex-wrap gap-2 border-b border-slate-200 pb-3">
        <button
          v-for="tab in [
            { id: 'neraca_saldo', label: 'Neraca Saldo' },
            { id: 'laba_rugi', label: 'Laba Rugi' },
            { id: 'neraca', label: 'Neraca' },
            { id: 'arus_kas', label: 'Arus Kas' },
          ]"
          :key="tab.id"
          type="button"
          class="rounded-md px-3 py-1.5 text-xs font-semibold transition"
          :class="
            activeTab === tab.id
              ? 'bg-emerald-600 text-white'
              : 'bg-slate-100 text-slate-700 hover:bg-slate-200'
          "
          @click="activeTab = tab.id as ReportTab"
        >
          {{ tab.label }}
        </button>
      </div>

      <div class="flex flex-wrap items-end justify-between gap-3">
        <div class="flex flex-wrap items-end gap-2">
          <button
            type="button"
            class="rounded border border-slate-300 bg-white px-2.5 py-1.5 text-xs font-semibold text-slate-700 hover:bg-slate-50"
            title="Shortcut: ["
            @click="shiftMonth(-1)"
          >
            ← Bulan Sebelumnya ([)
          </button>

          <template v-if="activeTab === 'neraca'">
            <div>
              <label for="lap-as-of" class="block text-[11px] font-semibold text-slate-600">Per Tanggal</label>
              <input
                id="lap-as-of"
                ref="asOfInput"
                v-model="asOfDate"
                type="date"
                class="rounded border border-slate-300 px-2.5 py-1 text-xs"
              />
            </div>
          </template>
          <template v-else>
            <div>
              <label for="lap-from" class="block text-[11px] font-semibold text-slate-600">Dari Tanggal</label>
              <input
                id="lap-from"
                ref="dateFromInput"
                v-model="dateFrom"
                type="date"
                class="rounded border border-slate-300 px-2.5 py-1 text-xs"
              />
            </div>
            <div>
              <label for="lap-to" class="block text-[11px] font-semibold text-slate-600">Sampai Tanggal</label>
              <input
                id="lap-to"
                v-model="dateTo"
                type="date"
                class="rounded border border-slate-300 px-2.5 py-1 text-xs"
              />
            </div>
          </template>

          <button
            type="button"
            class="rounded border border-slate-300 bg-white px-2.5 py-1.5 text-xs font-semibold text-slate-700 hover:bg-slate-50"
            title="Shortcut: ]"
            @click="shiftMonth(1)"
          >
            Bulan Berikutnya (]) →
          </button>
        </div>

        <div class="flex flex-wrap items-center gap-2 text-xs">
          <button
            type="button"
            class="rounded border border-slate-300 px-2.5 py-1.5 font-medium text-slate-700 hover:bg-slate-50"
            @click="setPresetMonth"
          >
            Bulan Ini
          </button>
          <button
            type="button"
            class="rounded border border-slate-300 px-2.5 py-1.5 font-medium text-slate-700 hover:bg-slate-50"
            @click="setPresetYear"
          >
            Tahun Berjalan
          </button>
          <label v-if="activeTab === 'laba_rugi'" class="inline-flex cursor-pointer items-center gap-1.5 pl-2 text-slate-700">
            <input v-model="showCompare" type="checkbox" class="rounded border-slate-300 text-emerald-600" />
            <span>Bandingkan Periode Sebelumnya</span>
          </label>
          <label v-if="activeTab === 'laba_rugi'" class="inline-flex cursor-pointer items-center gap-1.5 pl-1 text-slate-700">
            <input v-model="showPercent" type="checkbox" class="rounded border-slate-300 text-emerald-600" />
            <span>% Penjualan</span>
          </label>
        </div>
      </div>
    </div>

    <!-- Konten Laporan (Siap Cetak A4) -->
    <div class="report-print-area rounded-lg border border-slate-200 bg-white p-5 print:border-0 print:p-0">
      <div v-if="loading" class="py-10 text-center text-sm text-slate-500">
        Menghitung laporan di server...
      </div>

      <!-- 1. NERACA SALDO -->
      <template v-else-if="activeTab === 'neraca_saldo' && trialBalance">
        <div class="mb-4 text-center">
          <h2 class="text-base font-bold text-slate-900">NERACA SALDO</h2>
          <p class="text-xs text-slate-600">Periode {{ trialBalance.from }} s/d {{ trialBalance.to }}</p>
        </div>

        <div class="overflow-x-auto">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-50 text-slate-700">
              <tr>
                <th class="px-2.5 py-2 text-left font-semibold">Kode</th>
                <th class="px-2.5 py-2 text-left font-semibold">Nama Akun</th>
                <th class="px-2.5 py-2 text-center font-semibold">Normal</th>
                <th class="px-2.5 py-2 text-right font-semibold">Saldo Awal</th>
                <th class="px-2.5 py-2 text-right font-semibold">Mutasi Debit</th>
                <th class="px-2.5 py-2 text-right font-semibold">Mutasi Kredit</th>
                <th class="px-2.5 py-2 text-right font-semibold">Saldo Akhir (Debit)</th>
                <th class="px-2.5 py-2 text-right font-semibold">Saldo Akhir (Kredit)</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-100">
              <tr
                v-for="(row, idx) in trialBalance.rows"
                :key="row.account_id"
                class="cursor-pointer hover:bg-emerald-50"
                :class="selectedRowIndex === idx ? 'bg-emerald-50 ring-1 ring-inset ring-emerald-400' : ''"
                @click="openAccountLedger(row.account_id)"
              >
                <td class="px-2.5 py-1.5 font-mono text-slate-700">{{ row.code }}</td>
                <td class="px-2.5 py-1.5 font-medium text-slate-900">{{ row.name }}</td>
                <td class="px-2.5 py-1.5 text-center text-slate-600">{{ row.normal_balance }}</td>
                <td class="px-2.5 py-1.5 text-right font-mono tabular-nums">{{ formatRupiah(row.opening_balance) }}</td>
                <td class="px-2.5 py-1.5 text-right font-mono tabular-nums">{{ formatRupiah(row.mutation_debit) }}</td>
                <td class="px-2.5 py-1.5 text-right font-mono tabular-nums">{{ formatRupiah(row.mutation_credit) }}</td>
                <td class="px-2.5 py-1.5 text-right font-mono tabular-nums">
                  {{ row.closing_debit > 0 ? formatRupiah(row.closing_debit) : '-' }}
                </td>
                <td class="px-2.5 py-1.5 text-right font-mono tabular-nums">
                  {{ row.closing_credit > 0 ? formatRupiah(row.closing_credit) : '-' }}
                </td>
              </tr>
            </tbody>
            <tfoot class="border-t-2 border-slate-300 bg-slate-50 font-bold text-slate-900">
              <tr>
                <td colspan="4" class="px-2.5 py-2 text-right">TOTAL</td>
                <td class="px-2.5 py-2 text-right font-mono tabular-nums">
                  {{ formatRupiah(trialBalance.totals.mutation_debit) }}
                </td>
                <td class="px-2.5 py-2 text-right font-mono tabular-nums">
                  {{ formatRupiah(trialBalance.totals.mutation_credit) }}
                </td>
                <td class="px-2.5 py-2 text-right font-mono tabular-nums">
                  {{ formatRupiah(trialBalance.totals.closing_debit) }}
                </td>
                <td class="px-2.5 py-2 text-right font-mono tabular-nums">
                  {{ formatRupiah(trialBalance.totals.closing_credit) }}
                </td>
              </tr>
            </tfoot>
          </table>
        </div>
      </template>

      <!-- 2. LABA RUGI -->
      <template v-else-if="activeTab === 'laba_rugi' && incomeStatement">
        <div class="mb-4 text-center">
          <h2 class="text-base font-bold text-slate-900">LAPORAN LABA RUGI</h2>
          <p class="text-xs text-slate-600">Periode {{ incomeStatement.from }} s/d {{ incomeStatement.to }}</p>
        </div>

        <div class="overflow-x-auto">
          <table class="min-w-full text-xs">
            <thead class="border-b border-slate-300 bg-slate-50 text-slate-700">
              <tr>
                <th class="px-3 py-2 text-left font-semibold">Keterangan</th>
                <th class="px-3 py-2 text-right font-semibold">Periode Ini</th>
                <th v-if="showPercent" class="px-3 py-2 text-right font-semibold">%</th>
                <th v-if="incomeStatement.has_compare" class="px-3 py-2 text-right font-semibold">
                  Periode Sebelumnya
                </th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-100">
              <!-- Penjualan -->
              <tr class="bg-slate-50 font-bold text-slate-800">
                <td :colspan="2 + (showPercent ? 1 : 0) + (incomeStatement.has_compare ? 1 : 0)" class="px-3 py-1.5">
                  PENDAPATAN USAHA
                </td>
              </tr>
              <tr
                v-for="r in incomeStatement.sales_accounts"
                :key="r.account_id"
                class="cursor-pointer hover:bg-emerald-50"
                @click="openAccountLedger(r.account_id)"
              >
                <td class="px-3 py-1.5 pl-6 text-slate-800">
                  <span class="font-mono text-slate-500 mr-2">{{ r.code }}</span>{{ r.name }}
                </td>
                <td class="px-3 py-1.5 text-right font-mono tabular-nums">{{ formatRupiah(r.amount) }}</td>
                <td v-if="showPercent" class="px-3 py-1.5 text-right font-mono text-slate-500">
                  {{ formatPct(r.amount, incomeStatement.net_sales) }}
                </td>
                <td v-if="incomeStatement.has_compare" class="px-3 py-1.5 text-right font-mono tabular-nums">
                  {{ formatRupiah(r.compare_amount) }}
                </td>
              </tr>
              <tr class="bg-slate-50 font-bold text-slate-900">
                <td class="px-3 py-2">Penjualan Bersih</td>
                <td class="px-3 py-2 text-right font-mono tabular-nums">{{ formatRupiah(incomeStatement.net_sales) }}</td>
                <td v-if="showPercent" class="px-3 py-2 text-right font-mono">100.0%</td>
                <td v-if="incomeStatement.has_compare" class="px-3 py-2 text-right font-mono tabular-nums">
                  {{ formatRupiah(incomeStatement.compare_net_sales) }}
                </td>
              </tr>

              <!-- HPP -->
              <tr class="bg-slate-50 font-bold text-slate-800">
                <td :colspan="2 + (showPercent ? 1 : 0) + (incomeStatement.has_compare ? 1 : 0)" class="px-3 py-1.5">
                  HARGA POKOK PENJUALAN (HPP)
                </td>
              </tr>
              <tr
                v-for="r in incomeStatement.cogs_accounts"
                :key="r.account_id"
                class="cursor-pointer hover:bg-emerald-50"
                @click="openAccountLedger(r.account_id)"
              >
                <td class="px-3 py-1.5 pl-6 text-slate-800">
                  <span class="font-mono text-slate-500 mr-2">{{ r.code }}</span>{{ r.name }}
                </td>
                <td class="px-3 py-1.5 text-right font-mono tabular-nums">{{ formatRupiah(r.amount) }}</td>
                <td v-if="showPercent" class="px-3 py-1.5 text-right font-mono text-slate-500">
                  {{ formatPct(r.amount, incomeStatement.net_sales) }}
                </td>
                <td v-if="incomeStatement.has_compare" class="px-3 py-1.5 text-right font-mono tabular-nums">
                  {{ formatRupiah(r.compare_amount) }}
                </td>
              </tr>
              <tr class="bg-emerald-50 font-bold text-emerald-900">
                <td class="px-3 py-2">Laba Kotor</td>
                <td class="px-3 py-2 text-right font-mono tabular-nums">{{ formatRupiah(incomeStatement.gross_profit) }}</td>
                <td v-if="showPercent" class="px-3 py-2 text-right font-mono">
                  {{ formatPct(incomeStatement.gross_profit, incomeStatement.net_sales) }}
                </td>
                <td v-if="incomeStatement.has_compare" class="px-3 py-2 text-right font-mono tabular-nums">
                  {{ formatRupiah(incomeStatement.compare_gross_profit) }}
                </td>
              </tr>

              <!-- Beban Operasional -->
              <tr class="bg-slate-50 font-bold text-slate-800">
                <td :colspan="2 + (showPercent ? 1 : 0) + (incomeStatement.has_compare ? 1 : 0)" class="px-3 py-1.5">
                  BEBAN OPERASIONAL
                </td>
              </tr>
              <tr
                v-for="r in incomeStatement.operating_expense_accounts"
                :key="r.account_id"
                class="cursor-pointer hover:bg-emerald-50"
                @click="openAccountLedger(r.account_id)"
              >
                <td class="px-3 py-1.5 pl-6 text-slate-800">
                  <span class="font-mono text-slate-500 mr-2">{{ r.code }}</span>{{ r.name }}
                </td>
                <td class="px-3 py-1.5 text-right font-mono tabular-nums">{{ formatRupiah(r.amount) }}</td>
                <td v-if="showPercent" class="px-3 py-1.5 text-right font-mono text-slate-500">
                  {{ formatPct(r.amount, incomeStatement.net_sales) }}
                </td>
                <td v-if="incomeStatement.has_compare" class="px-3 py-1.5 text-right font-mono tabular-nums">
                  {{ formatRupiah(r.compare_amount) }}
                </td>
              </tr>
              <tr class="bg-slate-100 font-bold text-slate-900">
                <td class="px-3 py-2">Laba Usaha</td>
                <td class="px-3 py-2 text-right font-mono tabular-nums">{{ formatRupiah(incomeStatement.operating_profit) }}</td>
                <td v-if="showPercent" class="px-3 py-2 text-right font-mono">
                  {{ formatPct(incomeStatement.operating_profit, incomeStatement.net_sales) }}
                </td>
                <td v-if="incomeStatement.has_compare" class="px-3 py-2 text-right font-mono tabular-nums">
                  {{ formatRupiah(incomeStatement.compare_operating_profit) }}
                </td>
              </tr>

              <!-- Pendapatan & Beban Lain-lain -->
              <tr class="bg-slate-50 font-bold text-slate-800">
                <td :colspan="2 + (showPercent ? 1 : 0) + (incomeStatement.has_compare ? 1 : 0)" class="px-3 py-1.5">
                  PENDAPATAN &amp; BEBAN LAIN-LAIN
                </td>
              </tr>
              <tr
                v-for="r in incomeStatement.other_income_accounts"
                :key="r.account_id"
                class="cursor-pointer hover:bg-emerald-50"
                @click="openAccountLedger(r.account_id)"
              >
                <td class="px-3 py-1.5 pl-6 text-slate-800">
                  <span class="font-mono text-slate-500 mr-2">{{ r.code }}</span>{{ r.name }}
                </td>
                <td class="px-3 py-1.5 text-right font-mono tabular-nums">{{ formatRupiah(r.amount) }}</td>
                <td v-if="showPercent" class="px-3 py-1.5 text-right font-mono text-slate-500">
                  {{ formatPct(r.amount, incomeStatement.net_sales) }}
                </td>
                <td v-if="incomeStatement.has_compare" class="px-3 py-1.5 text-right font-mono tabular-nums">
                  {{ formatRupiah(r.compare_amount) }}
                </td>
              </tr>
              <tr
                v-for="r in incomeStatement.other_expense_accounts"
                :key="r.account_id"
                class="cursor-pointer hover:bg-emerald-50"
                @click="openAccountLedger(r.account_id)"
              >
                <td class="px-3 py-1.5 pl-6 text-slate-800">
                  <span class="font-mono text-slate-500 mr-2">{{ r.code }}</span>{{ r.name }}
                </td>
                <td class="px-3 py-1.5 text-right font-mono tabular-nums">{{ formatRupiah(-r.amount) }}</td>
                <td v-if="showPercent" class="px-3 py-1.5 text-right font-mono text-slate-500">
                  {{ formatPct(-r.amount, incomeStatement.net_sales) }}
                </td>
                <td v-if="incomeStatement.has_compare" class="px-3 py-1.5 text-right font-mono tabular-nums">
                  {{ formatRupiah(-r.compare_amount) }}
                </td>
              </tr>
              <tr class="bg-slate-100 font-bold text-slate-900">
                <td class="px-3 py-2">Laba (Rugi) Sebelum Pajak</td>
                <td class="px-3 py-2 text-right font-mono tabular-nums">
                  {{ formatRupiah(incomeStatement.profit_before_tax) }}
                </td>
                <td v-if="showPercent" class="px-3 py-2 text-right font-mono">
                  {{ formatPct(incomeStatement.profit_before_tax, incomeStatement.net_sales) }}
                </td>
                <td v-if="incomeStatement.has_compare" class="px-3 py-2 text-right font-mono tabular-nums">
                  {{ formatRupiah(incomeStatement.compare_profit_before_tax) }}
                </td>
              </tr>

              <!-- Pajak Penghasilan Final -->
              <tr
                v-for="r in incomeStatement.tax_accounts"
                :key="r.account_id"
                class="cursor-pointer hover:bg-emerald-50"
                @click="openAccountLedger(r.account_id)"
              >
                <td class="px-3 py-1.5 pl-6 text-slate-800">
                  <span class="font-mono text-slate-500 mr-2">{{ r.code }}</span>{{ r.name }}
                </td>
                <td class="px-3 py-1.5 text-right font-mono tabular-nums">{{ formatRupiah(-r.amount) }}</td>
                <td v-if="showPercent" class="px-3 py-1.5 text-right font-mono text-slate-500">
                  {{ formatPct(-r.amount, incomeStatement.net_sales) }}
                </td>
                <td v-if="incomeStatement.has_compare" class="px-3 py-1.5 text-right font-mono tabular-nums">
                  {{ formatRupiah(-r.compare_amount) }}
                </td>
              </tr>

              <!-- Laba Bersih -->
              <tr class="border-t-2 border-slate-400 bg-emerald-100 text-sm font-bold text-emerald-950">
                <td class="px-3 py-2.5">LABA (RUGI) BERSIH</td>
                <td class="px-3 py-2.5 text-right font-mono tabular-nums">{{ formatRupiah(incomeStatement.net_profit) }}</td>
                <td v-if="showPercent" class="px-3 py-2.5 text-right font-mono">
                  {{ formatPct(incomeStatement.net_profit, incomeStatement.net_sales) }}
                </td>
                <td v-if="incomeStatement.has_compare" class="px-3 py-2.5 text-right font-mono tabular-nums">
                  {{ formatRupiah(incomeStatement.compare_net_profit) }}
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </template>

      <!-- 3. NERACA -->
      <template v-else-if="activeTab === 'neraca' && balanceSheet">
        <div class="mb-4 text-center">
          <h2 class="text-base font-bold text-slate-900">NERACA (LAPORAN POSISI KEUANGAN)</h2>
          <p class="text-xs text-slate-600">Per Tanggal {{ balanceSheet.as_of }}</p>
        </div>

        <div class="grid grid-cols-1 gap-6 lg:grid-cols-2">
          <!-- Kiri: ASET -->
          <div class="space-y-3">
            <table class="min-w-full text-xs">
              <thead class="border-b border-slate-300 bg-slate-50 text-slate-700">
                <tr>
                  <th class="px-3 py-2 text-left font-bold">ASET</th>
                  <th class="px-3 py-2 text-right font-bold">Saldo</th>
                </tr>
              </thead>
              <tbody class="divide-y divide-slate-100">
                <tr class="bg-slate-50 font-semibold text-slate-700">
                  <td colspan="2" class="px-3 py-1.5">Aset Lancar</td>
                </tr>
                <tr
                  v-for="r in balanceSheet.current_assets"
                  :key="r.account_id"
                  class="cursor-pointer hover:bg-emerald-50"
                  @click="openAccountLedger(r.account_id)"
                >
                  <td class="px-3 py-1.5 pl-6 text-slate-800">
                    <span class="font-mono text-slate-500 mr-2">{{ r.code }}</span>{{ r.name }}
                  </td>
                  <td class="px-3 py-1.5 text-right font-mono tabular-nums">{{ formatRupiah(r.amount) }}</td>
                </tr>
                <tr class="font-semibold text-slate-900">
                  <td class="px-3 py-1.5">Total Aset Lancar</td>
                  <td class="px-3 py-1.5 text-right font-mono tabular-nums">
                    {{ formatRupiah(balanceSheet.total_current_assets) }}
                  </td>
                </tr>

                <tr class="bg-slate-50 font-semibold text-slate-700">
                  <td colspan="2" class="px-3 py-1.5">Aset Tetap</td>
                </tr>
                <tr
                  v-for="r in balanceSheet.fixed_assets"
                  :key="r.account_id"
                  class="cursor-pointer hover:bg-emerald-50"
                  @click="openAccountLedger(r.account_id)"
                >
                  <td class="px-3 py-1.5 pl-6 text-slate-800">
                    <span class="font-mono text-slate-500 mr-2">{{ r.code }}</span>{{ r.name }}
                  </td>
                  <td class="px-3 py-1.5 text-right font-mono tabular-nums">{{ formatRupiah(r.amount) }}</td>
                </tr>
                <tr class="font-semibold text-slate-900">
                  <td class="px-3 py-1.5">Total Aset Tetap</td>
                  <td class="px-3 py-1.5 text-right font-mono tabular-nums">
                    {{ formatRupiah(balanceSheet.total_fixed_assets) }}
                  </td>
                </tr>

                <tr class="border-t-2 border-slate-400 bg-emerald-100 text-sm font-bold text-emerald-950">
                  <td class="px-3 py-2">TOTAL ASET</td>
                  <td class="px-3 py-2 text-right font-mono tabular-nums">{{ formatRupiah(balanceSheet.total_assets) }}</td>
                </tr>
              </tbody>
            </table>
          </div>

          <!-- Kanan: KEWAJIBAN & EKUITAS -->
          <div class="space-y-3">
            <table class="min-w-full text-xs">
              <thead class="border-b border-slate-300 bg-slate-50 text-slate-700">
                <tr>
                  <th class="px-3 py-2 text-left font-bold">KEWAJIBAN &amp; EKUITAS</th>
                  <th class="px-3 py-2 text-right font-bold">Saldo</th>
                </tr>
              </thead>
              <tbody class="divide-y divide-slate-100">
                <tr class="bg-slate-50 font-semibold text-slate-700">
                  <td colspan="2" class="px-3 py-1.5">Kewajiban Jangka Pendek</td>
                </tr>
                <tr
                  v-for="r in balanceSheet.short_term_liabilities"
                  :key="r.account_id"
                  class="cursor-pointer hover:bg-emerald-50"
                  @click="openAccountLedger(r.account_id)"
                >
                  <td class="px-3 py-1.5 pl-6 text-slate-800">
                    <span class="font-mono text-slate-500 mr-2">{{ r.code }}</span>{{ r.name }}
                  </td>
                  <td class="px-3 py-1.5 text-right font-mono tabular-nums">{{ formatRupiah(r.amount) }}</td>
                </tr>
                <tr class="bg-slate-50 font-semibold text-slate-700">
                  <td colspan="2" class="px-3 py-1.5">Kewajiban Jangka Panjang</td>
                </tr>
                <tr
                  v-for="r in balanceSheet.long_term_liabilities"
                  :key="r.account_id"
                  class="cursor-pointer hover:bg-emerald-50"
                  @click="openAccountLedger(r.account_id)"
                >
                  <td class="px-3 py-1.5 pl-6 text-slate-800">
                    <span class="font-mono text-slate-500 mr-2">{{ r.code }}</span>{{ r.name }}
                  </td>
                  <td class="px-3 py-1.5 text-right font-mono tabular-nums">{{ formatRupiah(r.amount) }}</td>
                </tr>
                <tr class="font-semibold text-slate-900">
                  <td class="px-3 py-1.5">Total Kewajiban</td>
                  <td class="px-3 py-1.5 text-right font-mono tabular-nums">
                    {{ formatRupiah(balanceSheet.total_liabilities) }}
                  </td>
                </tr>

                <tr class="bg-slate-50 font-semibold text-slate-700">
                  <td colspan="2" class="px-3 py-1.5">Ekuitas</td>
                </tr>
                <tr
                  v-for="r in balanceSheet.equity_accounts"
                  :key="r.account_id"
                  class="cursor-pointer hover:bg-emerald-50"
                  @click="openAccountLedger(r.account_id)"
                >
                  <td class="px-3 py-1.5 pl-6 text-slate-800">
                    <span class="font-mono text-slate-500 mr-2">{{ r.code }}</span>{{ r.name }}
                  </td>
                  <td class="px-3 py-1.5 text-right font-mono tabular-nums">{{ formatRupiah(r.amount) }}</td>
                </tr>
                <tr>
                  <td class="px-3 py-1.5 pl-6 text-slate-800">
                    <span class="font-mono text-slate-500 mr-2">3400</span>Laba (Rugi) Berjalan
                  </td>
                  <td class="px-3 py-1.5 text-right font-mono tabular-nums">
                    {{ formatRupiah(balanceSheet.current_earnings) }}
                  </td>
                </tr>
                <tr class="font-semibold text-slate-900">
                  <td class="px-3 py-1.5">Total Ekuitas</td>
                  <td class="px-3 py-1.5 text-right font-mono tabular-nums">{{ formatRupiah(balanceSheet.total_equity) }}</td>
                </tr>

                <tr class="border-t-2 border-slate-400 bg-emerald-100 text-sm font-bold text-emerald-950">
                  <td class="px-3 py-2">TOTAL KEWAJIBAN + EKUITAS</td>
                  <td class="px-3 py-2 text-right font-mono tabular-nums">
                    {{ formatRupiah(balanceSheet.total_liabilities_and_equity) }}
                  </td>
                </tr>
              </tbody>
            </table>
          </div>
        </div>

        <!-- Baris Pemeriksaan Keseimbangan -->
        <div
          class="mt-4 flex items-center justify-between rounded border px-4 py-2 text-xs font-semibold"
          :class="
            Math.abs(balanceSheet.diff) < 0.01
              ? 'border-emerald-300 bg-emerald-50 text-emerald-900'
              : 'border-red-300 bg-red-50 text-red-800'
          "
        >
          <span>Pemeriksaan Neraca (Total Aset vs Total Kewajiban + Ekuitas)</span>
          <span>
            {{ Math.abs(balanceSheet.diff) < 0.01 ? 'Seimbang' : `Selisih ${formatRupiah(Math.abs(balanceSheet.diff))}` }}
          </span>
        </div>
      </template>

      <!-- 4. ARUS KAS SEDERHANA -->
      <template v-else-if="activeTab === 'arus_kas' && cashFlow">
        <div class="mb-4 text-center">
          <h2 class="text-base font-bold text-slate-900">ARUS KAS SEDERHANA (GABUNGAN KAS &amp; BANK)</h2>
          <p class="text-xs text-slate-600">Periode {{ cashFlow.from }} s/d {{ cashFlow.to }}</p>
        </div>

        <div class="overflow-x-auto">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-50 text-slate-700">
              <tr>
                <th class="px-3 py-2 text-left font-semibold">Sumber Aktivitas</th>
                <th class="px-3 py-2 text-right font-semibold">Penerimaan</th>
                <th class="px-3 py-2 text-right font-semibold">Pengeluaran</th>
                <th class="px-3 py-2 text-right font-semibold">Arus Kas Bersih</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-100">
              <tr class="bg-slate-50 font-semibold text-slate-800">
                <td colspan="3" class="px-3 py-2">Saldo Awal Kas &amp; Bank</td>
                <td class="px-3 py-2 text-right font-mono tabular-nums">{{ formatRupiah(cashFlow.opening_balance) }}</td>
              </tr>
              <tr v-for="g in cashFlow.groups" :key="g.source_type">
                <td class="px-3 py-2 font-medium text-slate-800">
                  {{ SOURCE_LABELS[g.source_type] || g.source_type }}
                </td>
                <td class="px-3 py-2 text-right font-mono tabular-nums">{{ formatRupiah(g.inflow) }}</td>
                <td class="px-3 py-2 text-right font-mono tabular-nums">{{ formatRupiah(g.outflow) }}</td>
                <td class="px-3 py-2 text-right font-mono tabular-nums">{{ formatRupiah(g.net) }}</td>
              </tr>
              <tr v-if="cashFlow.groups.length === 0">
                <td colspan="4" class="px-3 py-4 text-center text-slate-400">
                  Tidak ada mutasi arus kas pada periode ini (transfer antar kas tidak dihitung).
                </td>
              </tr>
            </tbody>
            <tfoot class="border-t-2 border-slate-300 bg-slate-50 font-bold text-slate-900">
              <tr>
                <td class="px-3 py-2">Total Mutasi Periode</td>
                <td class="px-3 py-2 text-right font-mono tabular-nums">{{ formatRupiah(cashFlow.total_inflow) }}</td>
                <td class="px-3 py-2 text-right font-mono tabular-nums">{{ formatRupiah(cashFlow.total_outflow) }}</td>
                <td class="px-3 py-2 text-right font-mono tabular-nums">{{ formatRupiah(cashFlow.net_change) }}</td>
              </tr>
              <tr class="bg-emerald-100 text-sm text-emerald-950">
                <td colspan="3" class="px-3 py-2.5">SALDO AKHIR KAS &amp; BANK</td>
                <td class="px-3 py-2.5 text-right font-mono tabular-nums">{{ formatRupiah(cashFlow.closing_balance) }}</td>
              </tr>
            </tfoot>
          </table>
        </div>

        <div
          class="mt-4 flex items-center justify-between rounded border px-4 py-2 text-xs font-semibold"
          :class="
            Math.abs(cashFlow.diff) < 0.01
              ? 'border-emerald-300 bg-emerald-50 text-emerald-900'
              : 'border-red-300 bg-red-50 text-red-800'
          "
        >
          <span>Cocok dengan Jumlah Saldo Akun Kas &amp; Bank ({{ formatRupiah(cashFlow.cash_accounts_total) }})</span>
          <span>
            {{ Math.abs(cashFlow.diff) < 0.01 ? 'Sama' : `Selisih ${formatRupiah(Math.abs(cashFlow.diff))}` }}
          </span>
        </div>
      </template>
    </div>
  </div>
</template>

<style scoped>
@media print {
  @page {
    size: A4 portrait;
    margin: 12mm;
  }
}
</style>

