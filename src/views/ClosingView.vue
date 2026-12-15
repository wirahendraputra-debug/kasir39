<script setup lang="ts">
import { computed, onMounted, ref } from 'vue'
import { useRouter } from 'vue-router'
import BaseModal from '@/components/BaseModal.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { downloadCsvFile } from '@/utils/csv'

interface PeriodRow {
  id: string
  year: number
  month: number
  start_date: string
  end_date: string
  status: 'open' | 'closed'
  closed_at: string | null
}

interface LateJournalRow {
  id: string
  number: string
  journal_date: string
  source_type: string
  source_id: string
  description: string
  original_date: string | null
  created_at: string
}

interface PeriodEventRow {
  id: string
  period_id: string
  year: number
  month: number
  action: 'close' | 'reopen' | 'year_close'
  reason: string
  created_at: string
}

interface AuditSnapshot {
  inventory: { ledger: number; source: number; diff: number }
  ap: { ledger: number; source: number; diff: number }
  sales: { ledger: number; source: number; diff: number }
  unbalanced_journals: number
  unposted_transactions: number
  late_journals: number
  unresolved_posting_errors: number
}

interface ClosingDashboard {
  periods: PeriodRow[]
  audit: AuditSnapshot
  late_journals: LateJournalRow[]
  events: PeriodEventRow[]
  active_closing_years: { year: number; journal_id: string; journal_number: string }[]
}

const MONTH_NAMES = [
  'Januari',
  'Februari',
  'Maret',
  'April',
  'Mei',
  'Juni',
  'Juli',
  'Agustus',
  'September',
  'Oktober',
  'November',
  'Desember',
]

const SOURCE_LABELS: Record<string, string> = {
  sale: 'Penjualan',
  purchase: 'Barang Masuk',
  supplier_payment: 'Pembayaran Hutang',
  stock_adjustment: 'Penyesuaian Stok',
  cash_in: 'Kas Masuk',
  cash_out: 'Kas Keluar',
  cash_transfer: 'Transfer Kas',
  reversal: 'Pembalikan',
  manual: 'Manual',
}

const router = useRouter()
const { showToast } = useToast()

const loading = ref(false)
const processing = ref(false)
const dashboard = ref<ClosingDashboard | null>(null)
const selectedPeriodIndex = ref(0)

// Modal Buka Kembali
const reopenModalOpen = ref(false)
const reopeningPeriod = ref<PeriodRow | null>(null)
const reopenReason = ref('')

// Modal Tutup Tahun
const yearCloseModalOpen = ref(false)
const selectedYear = ref<number>(new Date().getFullYear())

function formatPeriodLabel(year: number, month: number): string {
  return `${MONTH_NAMES[(month || 1) - 1] || month} ${year}`
}

function formatRupiah(value: number): string {
  const num = Math.round((Number(value) || 0) * 100) / 100
  const abs = Math.abs(num)
  const formatted = new Intl.NumberFormat('id-ID', {
    minimumFractionDigits: abs % 1 !== 0 ? 2 : 0,
    maximumFractionDigits: 2,
  }).format(abs)
  return num < 0 ? `-Rp ${formatted}` : `Rp ${formatted}`
}

function actionLabel(action: string): string {
  if (action === 'close') return 'Tutup Periode'
  if (action === 'reopen') return 'Buka Kembali'
  if (action === 'year_close') return 'Tutup Tahun'
  return action
}

const checklistItems = computed(() => {
  const a = dashboard.value?.audit
  if (!a) return []
  return [
    {
      label: 'Saldo Akun Persediaan vs Nilai Produk',
      ok: Math.abs(a.inventory.diff) < 0.01,
      statusText:
        Math.abs(a.inventory.diff) < 0.01
          ? 'Sama'
          : `Selisih ${formatRupiah(Math.abs(a.inventory.diff))}`,
    },
    {
      label: 'Saldo Akun Hutang Usaha vs Sisa Nota',
      ok: Math.abs(a.ap.diff) < 0.01,
      statusText:
        Math.abs(a.ap.diff) < 0.01 ? 'Sama' : `Selisih ${formatRupiah(Math.abs(a.ap.diff))}`,
    },
    {
      label: 'Mutasi Penjualan vs Penjualan Aktif',
      ok: Math.abs(a.sales.diff) < 0.01,
      statusText:
        Math.abs(a.sales.diff) < 0.01 ? 'Sama' : `Selisih ${formatRupiah(Math.abs(a.sales.diff))}`,
    },
    {
      label: 'Jurnal Tidak Seimbang',
      ok: a.unbalanced_journals === 0,
      statusText: a.unbalanced_journals === 0 ? '0 (Siap)' : `${a.unbalanced_journals} jurnal`,
    },
    {
      label: 'Transaksi Belum Terjurnal',
      ok: a.unposted_transactions === 0,
      statusText:
        a.unposted_transactions === 0 ? '0 (Siap)' : `${a.unposted_transactions} belum terjurnal`,
    },
    {
      label: 'Kegagalan Posting Belum Selesai',
      ok: a.unresolved_posting_errors === 0,
      statusText:
        a.unresolved_posting_errors === 0
          ? '0 (Siap)'
          : `${a.unresolved_posting_errors} error`,
    },
  ]
})

const allChecklistPassed = computed(() => checklistItems.value.every((i) => i.ok))

// Periode paling awal yang masih terbuka
const earliestOpenPeriodId = computed(() => {
  const open = (dashboard.value?.periods ?? []).filter((p) => p.status === 'open')
  if (open.length === 0) return null
  open.sort((a, b) => (a.year !== b.year ? a.year - b.year : a.month - b.month))
  return open[0].id
})

// Periode tertutup paling akhir
const latestClosedPeriodId = computed(() => {
  const closed = (dashboard.value?.periods ?? []).filter((p) => p.status === 'closed')
  if (closed.length === 0) return null
  closed.sort((a, b) => (a.year !== b.year ? b.year - a.year : b.month - a.month))
  return closed[0].id
})

const availableYears = computed(() => {
  const set = new Set<number>()
  for (const p of dashboard.value?.periods ?? []) {
    set.add(p.year)
  }
  return Array.from(set).sort((a, b) => b - a)
})

async function fetchDashboard() {
  loading.value = true
  try {
    const { data, error } = await supabase.rpc('get_closing_dashboard')
    if (error) {
      showToast(error.message || 'Gagal memuat data tutup buku.', 'error')
      return
    }
    dashboard.value = data as ClosingDashboard
    if (availableYears.value.length > 0 && !availableYears.value.includes(selectedYear.value)) {
      selectedYear.value = availableYears.value[0]
    }
  } finally {
    loading.value = false
  }
}

async function handleClosePeriod(period: PeriodRow) {
  if (processing.value) return
  processing.value = true
  try {
    const { error } = await supabase.rpc('close_period', { p_period_id: period.id })
    if (error) {
      showToast(error.message || 'Gagal menutup periode.', 'error')
      return
    }
    showToast(
      `Periode ${formatPeriodLabel(period.year, period.month)} berhasil ditutup.`,
      'success'
    )
    await fetchDashboard()
  } finally {
    processing.value = false
  }
}

function openReopenModal(period: PeriodRow) {
  reopeningPeriod.value = period
  reopenReason.value = ''
  reopenModalOpen.value = true
}

async function confirmReopenPeriod() {
  if (!reopeningPeriod.value || !reopenReason.value.trim() || processing.value) return
  processing.value = true
  try {
    const { error } = await supabase.rpc('reopen_period', {
      p_period_id: reopeningPeriod.value.id,
      p_reason: reopenReason.value.trim(),
    })
    if (error) {
      showToast(error.message || 'Gagal membuka kembali periode.', 'error')
      return
    }
    const label = formatPeriodLabel(reopeningPeriod.value.year, reopeningPeriod.value.month)
    reopenModalOpen.value = false
    showToast(`Periode ${label} berhasil dibuka kembali.`, 'success')
    await fetchDashboard()
  } finally {
    processing.value = false
  }
}

async function confirmCloseYear() {
  if (processing.value) return
  processing.value = true
  try {
    const { data, error } = await supabase.rpc('close_year', { p_year: selectedYear.value })
    if (error) {
      showToast(error.message || 'Gagal menutup buku tahunan.', 'error')
      return
    }
    const res = data as { journal_number?: string | null }
    yearCloseModalOpen.value = false
    showToast(
      res.journal_number
        ? `Tutup tahun ${selectedYear.value} selesai (${res.journal_number}).`
        : `Tutup tahun ${selectedYear.value} selesai.`,
      'success'
    )
    await fetchDashboard()
  } finally {
    processing.value = false
  }
}

async function downloadClosingPackage(period: PeriodRow) {
  if (processing.value) return
  processing.value = true
  try {
    const { data, error } = await supabase.rpc('get_closing_package', { p_period_id: period.id })
    if (error) {
      showToast(error.message || 'Gagal mengunduh paket tutup buku.', 'error')
      return
    }

    const pkg = data as {
      period: PeriodRow
      journals: Array<{
        number: string
        journal_date: string
        source_type: string
        description: string
        is_late: boolean
        line_no: number
        account_code: string
        account_name: string
        debit: number
        credit: number
        memo: string
      }>
      trial_balance: {
        rows: Array<{
          code: string
          name: string
          normal_balance: string
          opening_balance: number
          mutation_debit: number
          mutation_credit: number
          closing_balance: number
        }>
      }
      income_statement: {
        net_sales: number
        total_cogs: number
        gross_profit: number
        total_operating_expenses: number
        operating_profit: number
        total_other_income: number
        total_other_expense: number
        profit_before_tax: number
        total_tax: number
        net_profit: number
      }
      balance_sheet: {
        total_current_assets: number
        total_fixed_assets: number
        total_assets: number
        total_short_term_liabilities: number
        total_long_term_liabilities: number
        total_liabilities: number
        current_earnings: number
        total_equity: number
        total_liabilities_and_equity: number
      }
    }

    const ym = `${period.year}-${String(period.month).padStart(2, '0')}`

    // 1. Jurnal Umum
    downloadCsvFile(`paket-${ym}-jurnal-umum.csv`, [
      ['No. Jurnal', 'Tanggal', 'Sumber', 'Terlambat', 'Deskripsi', 'Baris', 'Kode Akun', 'Nama Akun', 'Debit', 'Kredit', 'Memo'],
      ...pkg.journals.map((j) => [
        j.number,
        j.journal_date,
        j.source_type,
        j.is_late ? 'Ya' : 'Tidak',
        j.description,
        j.line_no,
        j.account_code,
        j.account_name,
        j.debit,
        j.credit,
        j.memo,
      ]),
    ])

    // 2. Neraca Saldo
    downloadCsvFile(`paket-${ym}-neraca-saldo.csv`, [
      ['Kode', 'Nama Akun', 'Normal', 'Saldo Awal', 'Mutasi Debit', 'Mutasi Kredit', 'Saldo Akhir'],
      ...pkg.trial_balance.rows.map((r) => [
        r.code,
        r.name,
        r.normal_balance,
        r.opening_balance,
        r.mutation_debit,
        r.mutation_credit,
        r.closing_balance,
      ]),
    ])

    // 3. Laba Rugi
    const inc = pkg.income_statement
    downloadCsvFile(`paket-${ym}-laba-rugi.csv`, [
      ['Pos Laporan', 'Nominal'],
      ['Penjualan Bersih', inc.net_sales],
      ['HPP', inc.total_cogs],
      ['Laba Kotor', inc.gross_profit],
      ['Beban Operasional', inc.total_operating_expenses],
      ['Laba Usaha', inc.operating_profit],
      ['Pendapatan Lain-lain', inc.total_other_income],
      ['Beban Lain-lain', inc.total_other_expense],
      ['Laba Sebelum Pajak', inc.profit_before_tax],
      ['Pajak Penghasilan Final', inc.total_tax],
      ['Laba (Rugi) Bersih', inc.net_profit],
    ])

    // 4. Neraca
    const bs = pkg.balance_sheet
    downloadCsvFile(`paket-${ym}-neraca.csv`, [
      ['Pos Neraca', 'Saldo'],
      ['Total Aset Lancar', bs.total_current_assets],
      ['Total Aset Tetap', bs.total_fixed_assets],
      ['Total Aset', bs.total_assets],
      ['Total Kewajiban Jangka Pendek', bs.total_short_term_liabilities],
      ['Total Kewajiban Jangka Panjang', bs.total_long_term_liabilities],
      ['Total Kewajiban', bs.total_liabilities],
      ['Laba (Rugi) Berjalan', bs.current_earnings],
      ['Total Ekuitas', bs.total_equity],
      ['Total Kewajiban + Ekuitas', bs.total_liabilities_and_equity],
    ])

    showToast(`Paket tutup buku ${ym} (4 file CSV) berhasil diunduh.`, 'success')
  } finally {
    processing.value = false
  }
}

function goToTransaction(lj: LateJournalRow) {
  if (lj.source_type === 'sale' || lj.source_type === 'reversal') {
    void router.push('/riwayat')
  } else if (lj.source_type === 'purchase') {
    void router.push('/barang-masuk')
  } else if (lj.source_type === 'supplier_payment') {
    void router.push('/riwayat-pembayaran')
  } else if (
    lj.source_type === 'cash_in' ||
    lj.source_type === 'cash_out' ||
    lj.source_type === 'cash_transfer'
  ) {
    void router.push('/kas-bank')
  } else {
    void router.push({ path: '/jurnal-umum', query: { late: '1' } })
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'F4',
      label: 'Muat Ulang',
      handler: () => {
        if (!loading.value) void fetchDashboard()
      },
    },
    {
      key: 'ArrowDown',
      label: 'Baris Berikutnya',
      handler: () => {
        const len = dashboard.value?.periods.length ?? 0
        if (len > 0) selectedPeriodIndex.value = Math.min(len - 1, selectedPeriodIndex.value + 1)
      },
    },
    {
      key: 'ArrowUp',
      label: 'Baris Sebelumnya',
      handler: () => {
        if ((dashboard.value?.periods.length ?? 0) > 0) {
          selectedPeriodIndex.value = Math.max(0, selectedPeriodIndex.value - 1)
        }
      },
    },
  ],
  [
    { keys: 'F4', label: 'Muat Ulang' },
    { keys: '↑ / ↓', label: 'Pilih Periode' },
    { keys: 'Esc', label: 'Tutup Modal' },
  ]
)

onMounted(fetchDashboard)
</script>

<template>
  <div class="space-y-4">
    <div class="flex flex-wrap items-start justify-between gap-3">
      <div>
        <h1 class="text-xl font-bold text-slate-900">Tutup Buku Bulanan &amp; Tahunan</h1>
        <p class="text-sm text-slate-500">
          Kunci periode akuntansi yang sudah diaudit dan tutup tahun buku untuk memindahkan laba/rugi ke Laba Ditahan.
        </p>
      </div>
      <div class="flex items-center gap-2">
        <button
          type="button"
          :disabled="loading || processing"
          class="rounded-md border border-slate-300 bg-white px-3 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50"
          @click="fetchDashboard"
        >
          Muat Ulang (F4)
        </button>
        <button
          type="button"
          :disabled="processing || availableYears.length === 0"
          class="rounded-md bg-slate-800 px-3 py-2 text-xs font-semibold text-white hover:bg-slate-900 disabled:bg-slate-300"
          @click="yearCloseModalOpen = true"
        >
          Tutup Tahun
        </button>
      </div>
    </div>

    <!-- Peringatan Antrean Offline -->
    <div class="rounded-lg border border-amber-300 bg-amber-50 px-4 py-3 text-xs text-amber-900">
      <strong>Perhatian:</strong> Pastikan antrean sync di PC kasir kosong sebelum menutup periode (server tidak dapat melihat antrean lokal di browser kasir).
    </div>

    <div v-if="loading && !dashboard" class="rounded-lg border border-slate-200 bg-white p-6 text-center text-sm text-slate-500">
      Memuat daftar periode...
    </div>

    <template v-else-if="dashboard">
      <!-- Checklist Syarat Tutup Buku -->
      <div class="rounded-lg border border-slate-200 bg-white p-4 space-y-2">
        <h2 class="text-sm font-bold text-slate-900">Syarat Tutup Periode (Pemeriksaan Akuntansi)</h2>
        <div class="grid grid-cols-1 gap-2 sm:grid-cols-2 lg:grid-cols-3">
          <div
            v-for="item in checklistItems"
            :key="item.label"
            class="flex items-center justify-between rounded border px-3 py-2 text-xs"
            :class="item.ok ? 'border-emerald-200 bg-emerald-50' : 'border-red-200 bg-red-50'"
          >
            <span class="text-slate-800">{{ item.label }}</span>
            <span class="font-semibold" :class="item.ok ? 'text-emerald-800' : 'text-red-700'">
              {{ item.statusText }}
            </span>
          </div>
        </div>
      </div>

      <!-- Tabel Periode -->
      <div class="rounded-lg border border-slate-200 bg-white p-4 space-y-3">
        <h2 class="text-sm font-bold text-slate-900">Daftar Periode Pembukuan</h2>
        <div class="overflow-x-auto rounded border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-50 text-slate-700">
              <tr>
                <th class="px-3 py-2 text-left font-semibold">Periode</th>
                <th class="px-3 py-2 text-left font-semibold">Rentang Tanggal</th>
                <th class="px-3 py-2 text-center font-semibold">Status</th>
                <th class="px-3 py-2 text-right font-semibold">Aksi</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-100 bg-white">
              <tr
                v-for="(p, idx) in dashboard.periods"
                :key="p.id"
                :class="selectedPeriodIndex === idx ? 'bg-emerald-50/60' : ''"
              >
                <td class="px-3 py-2 font-semibold text-slate-900">
                  {{ formatPeriodLabel(p.year, p.month) }}
                </td>
                <td class="px-3 py-2 font-mono text-slate-600">{{ p.start_date }} s/d {{ p.end_date }}</td>
                <td class="px-3 py-2 text-center">
                  <span
                    class="inline-flex rounded-full px-2.5 py-0.5 text-[11px] font-semibold"
                    :class="
                      p.status === 'closed'
                        ? 'bg-slate-200 text-slate-800'
                        : 'bg-emerald-100 text-emerald-800'
                    "
                  >
                    {{ p.status === 'closed' ? 'Ditutup' : 'Terbuka' }}
                  </span>
                </td>
                <td class="px-3 py-2 text-right space-x-1.5">
                  <button
                    type="button"
                    class="rounded border border-slate-300 bg-white px-2.5 py-1 text-[11px] font-semibold text-slate-700 hover:bg-slate-50"
                    :disabled="processing"
                    @click="downloadClosingPackage(p)"
                  >
                    Unduh Paket Tutup Buku
                  </button>
                  <button
                    v-if="p.status === 'open' && p.id === earliestOpenPeriodId"
                    type="button"
                    class="rounded bg-emerald-600 px-2.5 py-1 text-[11px] font-semibold text-white hover:bg-emerald-700 disabled:bg-slate-300"
                    :disabled="processing || !allChecklistPassed"
                    @click="handleClosePeriod(p)"
                  >
                    Tutup Periode
                  </button>
                  <button
                    v-if="p.status === 'closed' && p.id === latestClosedPeriodId"
                    type="button"
                    class="rounded bg-amber-600 px-2.5 py-1 text-[11px] font-semibold text-white hover:bg-amber-700 disabled:bg-slate-300"
                    :disabled="processing"
                    @click="openReopenModal(p)"
                  >
                    Buka Kembali
                  </button>
                </td>
              </tr>
              <tr v-if="dashboard.periods.length === 0">
                <td colspan="4" class="px-3 py-4 text-center text-slate-400">
                  Belum ada periode pembukuan. Atur Tanggal Mulai di Pengaturan Akuntansi.
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>

      <!-- Jurnal Terlambat -->
      <div class="rounded-lg border border-slate-200 bg-white p-4 space-y-3">
        <div class="flex items-center justify-between">
          <h2 class="text-sm font-bold text-slate-900">
            Jurnal Terlambat ({{ dashboard.late_journals.length }})
          </h2>
          <button
            type="button"
            class="text-xs font-semibold text-teal-700 hover:underline"
            @click="router.push({ path: '/jurnal-umum', query: { late: '1' } })"
          >
            Lihat Semua di Jurnal Umum →
          </button>
        </div>

        <div class="overflow-x-auto rounded border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-50 text-slate-700">
              <tr>
                <th class="px-3 py-2 text-left font-semibold">No. Jurnal</th>
                <th class="px-3 py-2 text-left font-semibold">Tgl Dibukukan</th>
                <th class="px-3 py-2 text-left font-semibold">Tgl Asli</th>
                <th class="px-3 py-2 text-left font-semibold">Sumber</th>
                <th class="px-3 py-2 text-left font-semibold">Deskripsi</th>
                <th class="px-3 py-2 text-right font-semibold">Tautan</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-100 bg-white">
              <tr v-for="lj in dashboard.late_journals" :key="lj.id">
                <td class="px-3 py-2 font-mono font-semibold text-slate-900">{{ lj.number }}</td>
                <td class="px-3 py-2 font-mono text-slate-700">{{ lj.journal_date }}</td>
                <td class="px-3 py-2 font-mono text-amber-800">{{ lj.original_date || '-' }}</td>
                <td class="px-3 py-2 text-slate-700">{{ SOURCE_LABELS[lj.source_type] || lj.source_type }}</td>
                <td class="px-3 py-2 text-slate-600">{{ lj.description }}</td>
                <td class="px-3 py-2 text-right">
                  <button
                    type="button"
                    class="text-xs font-semibold text-teal-700 hover:underline"
                    @click="goToTransaction(lj)"
                  >
                    Buka Transaksi →
                  </button>
                </td>
              </tr>
              <tr v-if="dashboard.late_journals.length === 0">
                <td colspan="6" class="px-3 py-4 text-center text-slate-400">
                  Tidak ada jurnal terlambat.
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>

      <!-- Riwayat Peristiwa Periode -->
      <div v-if="dashboard.events.length > 0" class="rounded-lg border border-slate-200 bg-white p-4 space-y-2">
        <h2 class="text-sm font-bold text-slate-900">Riwayat Tutup / Buka Periode</h2>
        <div class="overflow-x-auto rounded border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-50 text-slate-700">
              <tr>
                <th class="px-3 py-2 text-left font-semibold">Waktu</th>
                <th class="px-3 py-2 text-left font-semibold">Periode</th>
                <th class="px-3 py-2 text-left font-semibold">Aksi</th>
                <th class="px-3 py-2 text-left font-semibold">Alasan</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-100 bg-white">
              <tr v-for="ev in dashboard.events" :key="ev.id">
                <td class="px-3 py-1.5 font-mono text-slate-600">{{ ev.created_at.slice(0, 19).replace('T', ' ') }}</td>
                <td class="px-3 py-1.5 font-medium text-slate-900">{{ formatPeriodLabel(ev.year, ev.month) }}</td>
                <td class="px-3 py-1.5 text-slate-700">{{ actionLabel(ev.action) }}</td>
                <td class="px-3 py-1.5 text-slate-600">{{ ev.reason || '-' }}</td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </template>

    <!-- Modal Buka Kembali Periode -->
    <BaseModal v-model="reopenModalOpen" title="Buka Kembali Periode" size="md">
      <form class="space-y-3" @submit.prevent="confirmReopenPeriod">
        <p class="text-xs text-slate-600">
          Membuka kembali periode
          <strong>{{ reopeningPeriod ? formatPeriodLabel(reopeningPeriod.year, reopeningPeriod.month) : '' }}</strong>.
          Jika periode ini memiliki jurnal penutup tahun aktif, balik jurnal penutup terlebih dahulu.
        </p>
        <div>
          <label class="mb-1 block text-xs font-semibold text-slate-700">Alasan Pembukaan Kembali (Wajib)</label>
          <input
            v-model="reopenReason"
            data-autofocus
            type="text"
            placeholder="Contoh: Koreksi faktur pembelian bulan tersebut"
            class="w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-emerald-500 focus:outline-none"
          />
        </div>
        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50"
            @click="reopenModalOpen = false"
          >
            Batal
          </button>
          <button
            type="submit"
            class="rounded-md bg-amber-600 px-4 py-2 text-xs font-semibold text-white hover:bg-amber-700 disabled:bg-slate-300"
            :disabled="processing || !reopenReason.trim()"
          >
            {{ processing ? 'Memproses...' : 'Buka Kembali Periode' }}
          </button>
        </div>
      </form>
    </BaseModal>

    <!-- Modal Tutup Tahun -->
    <BaseModal v-model="yearCloseModalOpen" title="Tutup Buku Tahunan" size="md">
      <form class="space-y-3" @submit.prevent="confirmCloseYear">
        <p class="text-xs text-slate-600">
          Menutup tahun buku akan memindahkan seluruh saldo akun pendapatan, beban (termasuk HPP, pendapatan/beban lain), dan Prive ke akun <strong>Laba Ditahan</strong> melalui satu jurnal penutup, lalu menutup periode bulan Desember.
        </p>
        <div>
          <label class="mb-1 block text-xs font-semibold text-slate-700">Pilih Tahun</label>
          <select
            v-model.number="selectedYear"
            data-autofocus
            class="w-full rounded-md border border-slate-300 px-3 py-2 text-sm focus:border-emerald-500 focus:outline-none"
          >
            <option v-for="y in availableYears" :key="y" :value="y">{{ y }}</option>
          </select>
        </div>
        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50"
            @click="yearCloseModalOpen = false"
          >
            Batal
          </button>
          <button
            type="submit"
            class="rounded-md bg-emerald-600 px-4 py-2 text-xs font-semibold text-white hover:bg-emerald-700 disabled:bg-slate-300"
            :disabled="processing"
          >
            {{ processing ? 'Memproses...' : 'Tutup Tahun Sekarang' }}
          </button>
        </div>
      </form>
    </BaseModal>
  </div>
</template>

