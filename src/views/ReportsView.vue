<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import MobileReportsPanel from '@/components/mobile/MobileReportsPanel.vue'
import { useDevice } from '@/composables/useDevice'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { downloadCsvFile } from '@/utils/csv'
import { fetchAllPages } from '@/utils/supabasePagination'

interface ReportSaleItem {
  product_id: string
  qty: number
  price: number
  buy_price: number
  products?: { code: string; name: string; unit: string } | null
}

interface ReportSale {
  id: string
  number: string
  total: number
  payment_method_code: string
  created_at: string
  sale_items: ReportSaleItem[]
}

interface PaymentMethodSummaryRow {
  code: string
  label: string
  count: number
  total: number
}

interface TopProductRow {
  productId: string
  code: string
  name: string
  unit: string
  qty: number
  revenue: number
  cost: number
  profit: number
}

interface DailySummaryRow {
  date: string
  count: number
  revenue: number
  profit: number
}

interface BackupTableDef {
  table: string
  label: string
  orderBy: string
}

const BACKUP_TABLES: BackupTableDef[] = [
  { table: 'categories', label: 'Kategori', orderBy: 'created_at' },
  { table: 'units', label: 'Satuan', orderBy: 'created_at' },
  { table: 'products', label: 'Produk', orderBy: 'created_at' },
  { table: 'product_units', label: 'Konversi Satuan Produk', orderBy: 'created_at' },
  { table: 'suppliers', label: 'Supplier', orderBy: 'created_at' },
  { table: 'purchases', label: 'Barang Masuk (Nota)', orderBy: 'created_at' },
  { table: 'purchase_items', label: 'Barang Masuk (Item)', orderBy: 'created_at' },
  { table: 'stock_movements', label: 'Kartu Stok (Movement)', orderBy: 'created_at' },
  { table: 'sales', label: 'Penjualan (Nota)', orderBy: 'created_at' },
  { table: 'sale_items', label: 'Penjualan (Item)', orderBy: 'created_at' },
]

function getMakassarToday(): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Makassar',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(new Date())
}

function addDaysToYmd(ymd: string, days: number): string {
  const [y, m, d] = ymd.split('-').map(Number)
  const dt = new Date(Date.UTC(y, m - 1, d + days))
  return dt.toISOString().slice(0, 10)
}

function getNextMonthYm(ym: string): string {
  const [y, m] = ym.split('-').map(Number)
  if (m === 12) return `${y + 1}-01`
  return `${y}-${String(m + 1).padStart(2, '0')}`
}

function getMakassarDateFromIso(iso: string): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Makassar',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(new Date(iso))
}

const mode = ref<'daily' | 'monthly'>('daily')
const selectedDate = ref(getMakassarToday())
const selectedMonth = ref(getMakassarToday().slice(0, 7))
const periodInput = ref<HTMLInputElement | null>(null)

const loading = ref(false)
const reportError = ref('')
const sales = ref<ReportSale[]>([])

const exportingTable = ref('')
const exportingAll = ref(false)
const backupStatus = ref('')
const backupError = ref('')
const { isMobile } = useDevice()
const { showToast } = useToast()

watch(reportError, (msg) => {
  if (msg) {
    showToast(msg, 'error')
    reportError.value = ''
  }
})

watch(backupError, (msg) => {
  if (msg) {
    showToast(msg, 'error')
    backupError.value = ''
  }
})

watch(backupStatus, (msg) => {
  if (msg) {
    showToast(msg, 'success')
    backupStatus.value = ''
  }
})

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(value)
}

function getRangeIso(): { startIso: string; endIso: string } {
  if (mode.value === 'daily') {
    const startIso = `${selectedDate.value}T00:00:00+08:00`
    const endIso = `${addDaysToYmd(selectedDate.value, 1)}T00:00:00+08:00`
    return { startIso, endIso }
  }
  const startIso = `${selectedMonth.value}-01T00:00:00+08:00`
  const endIso = `${getNextMonthYm(selectedMonth.value)}-01T00:00:00+08:00`
  return { startIso, endIso }
}

async function fetchReport() {
  if (mode.value === 'daily' && !selectedDate.value) return
  if (mode.value === 'monthly' && !selectedMonth.value) return

  loading.value = true
  reportError.value = ''
  const { startIso, endIso } = getRangeIso()

  try {
    const rows = await fetchAllPages<Record<string, unknown>>((from, to) =>
      supabase
        .from('sales')
        .select(
          'id, number, total, payment_method_code, created_at, sale_items(product_id, qty, price, buy_price, products(code, name, unit))'
        )
        .eq('status', 'completed')
        .gte('created_at', startIso)
        .lt('created_at', endIso)
        .order('created_at', { ascending: true })
        .range(from, to)
    )

    sales.value = rows.map((r) => {
      const rawItems = Array.isArray(r.sale_items) ? r.sale_items : []
      return {
        id: String(r.id),
        number: String(r.number),
        total: Number(r.total),
        payment_method_code: r.payment_method_code ? String(r.payment_method_code) : 'tunai',
        created_at: String(r.created_at),
        sale_items: rawItems.map((it: Record<string, unknown>) => ({
          product_id: String(it.product_id),
          qty: Number(it.qty),
          price: Number(it.price),
          buy_price: Number(it.buy_price),
          products: Array.isArray(it.products)
            ? ((it.products[0] as { code: string; name: string; unit: string }) ?? null)
            : ((it.products as { code: string; name: string; unit: string } | null) ?? null),
        })),
      }
    })
  } catch {
    reportError.value = 'Gagal memuat data laporan. Periksa koneksi internet Anda.'
  } finally {
    loading.value = false
  }
}

watch([mode, selectedDate, selectedMonth], () => {
  fetchReport()
})

const totalTransactions = computed(() => sales.value.length)

const totalOmzet = computed(() =>
  sales.value.reduce((sum, s) => sum + s.total, 0)
)

const totalCost = computed(() =>
  sales.value.reduce(
    (sum, s) =>
      sum +
      s.sale_items.reduce((itemSum, it) => itemSum + it.qty * it.buy_price, 0),
    0
  )
)

const grossProfit = computed(() =>
  sales.value.reduce(
    (sum, s) =>
      sum +
      s.sale_items.reduce((itemSum, it) => itemSum + it.qty * (it.price - it.buy_price), 0),
    0
  )
)

const topProducts = computed<TopProductRow[]>(() => {
  const map = new Map<string, TopProductRow>()

  for (const sale of sales.value) {
    for (const item of sale.sale_items) {
      const existing = map.get(item.product_id)
      const revenue = item.qty * item.price
      const cost = item.qty * item.buy_price
      const profit = revenue - cost

      if (existing) {
        existing.qty += item.qty
        existing.revenue += revenue
        existing.cost += cost
        existing.profit += profit
      } else {
        map.set(item.product_id, {
          productId: item.product_id,
          code: item.products?.code ?? '-',
          name: item.products?.name ?? 'Produk',
          unit: item.products?.unit ?? 'pcs',
          qty: item.qty,
          revenue,
          cost,
          profit,
        })
      }
    }
  }

  return Array.from(map.values()).sort((a, b) => b.qty - a.qty)
})

const paymentMethodSummary = computed<PaymentMethodSummaryRow[]>(() => {
  const labels: Record<string, string> = {
    tunai: 'Tunai',
    qris: 'QRIS',
    transfer: 'Transfer Bank',
  }
  const map = new Map<string, PaymentMethodSummaryRow>()
  for (const sale of sales.value) {
    const code = sale.payment_method_code || 'tunai'
    const existing = map.get(code)
    if (existing) {
      existing.count += 1
      existing.total += sale.total
    } else {
      map.set(code, {
        code,
        label: labels[code] ?? code.toUpperCase(),
        count: 1,
        total: sale.total,
      })
    }
  }
  return Array.from(map.values()).sort((a, b) => b.total - a.total)
})

const dailyBreakdown = computed<DailySummaryRow[]>(() => {
  const map = new Map<string, DailySummaryRow>()

  for (const sale of sales.value) {
    const dateKey = getMakassarDateFromIso(sale.created_at)
    const saleProfit = sale.sale_items.reduce(
      (sum, it) => sum + it.qty * (it.price - it.buy_price),
      0
    )
    const existing = map.get(dateKey)
    if (existing) {
      existing.count += 1
      existing.revenue += sale.total
      existing.profit += saleProfit
    } else {
      map.set(dateKey, {
        date: dateKey,
        count: 1,
        revenue: sale.total,
        profit: saleProfit,
      })
    }
  }

  return Array.from(map.values()).sort((a, b) => a.date.localeCompare(b.date))
})

async function exportSingleTable(def: BackupTableDef, dateStamp: string) {
  const rows = await fetchAllPages<Record<string, unknown>>((from, to) =>
    supabase
      .from(def.table)
      .select('*')
      .order(def.orderBy, { ascending: true })
      .range(from, to)
  )

  if (rows.length === 0) {
    downloadCsvFile(`backup-${def.table}-${dateStamp}.csv`, [['(kosong)']])
    return 0
  }

  const headers = Object.keys(rows[0])
  const csvRows: Array<Array<string | number>> = [
    headers,
    ...rows.map((r) =>
      headers.map((h) => {
        const val = r[h]
        if (val === null || val === undefined) return ''
        if (typeof val === 'object') return JSON.stringify(val)
        return String(val)
      })
    ),
  ]

  downloadCsvFile(`backup-${def.table}-${dateStamp}.csv`, csvRows)
  return rows.length
}

async function handleExportTable(def: BackupTableDef) {
  if (exportingTable.value || exportingAll.value) return
  exportingTable.value = def.table
  backupError.value = ''
  backupStatus.value = ''

  try {
    const count = await exportSingleTable(def, getMakassarToday())
    backupStatus.value = `Berhasil export tabel ${def.label} (${count} baris).`
  } catch {
    backupError.value = `Gagal mengexport tabel ${def.label}.`
  } finally {
    exportingTable.value = ''
  }
}

async function handleExportAll() {
  if (exportingAll.value || exportingTable.value) return
  exportingAll.value = true
  backupError.value = ''
  backupStatus.value = ''

  const stamp = getMakassarToday()
  let totalRows = 0

  try {
    for (const def of BACKUP_TABLES) {
      totalRows += await exportSingleTable(def, stamp)
    }
    backupStatus.value = `Backup semua tabel selesai (${BACKUP_TABLES.length} file CSV, total ${totalRows} baris).`
  } catch {
    backupError.value = 'Gagal menyelesaikan backup semua tabel. Periksa koneksi internet Anda.'
  } finally {
    exportingAll.value = false
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'F4',
      label: 'Pilih Periode',
      handler: () => {
        periodInput.value?.focus()
      },
    },
    {
      key: 'F2',
      label: 'Muat Ulang',
      handler: () => {
        fetchReport()
      },
    },
  ],
  [
    { keys: 'Alt+M', label: 'Menu' },
    { keys: 'F4', label: 'Pilih Tanggal/Bulan' },
    { keys: 'F2', label: 'Muat Ulang' },
  ]
)

onMounted(() => {
  periodInput.value?.focus()
  fetchReport()
})
</script>

<template>
  <MobileReportsPanel v-if="isMobile" />
  <section v-else class="space-y-6">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Laporan &amp; Backup</h2>
        <p class="text-xs text-slate-600">
          Zona waktu <strong>Asia/Makassar (WITA)</strong>. Transaksi batal tidak dihitung.
        </p>
      </div>

      <button
        type="button"
        :disabled="loading"
        class="rounded-md border border-slate-300 bg-white px-3 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100 disabled:opacity-50"
        @click="fetchReport"
      >
        {{ loading ? 'Memuat...' : 'Muat Ulang (F2)' }}
      </button>
    </div>

    <div class="flex flex-wrap items-center gap-3 rounded-lg border border-slate-200 bg-white p-4 shadow-sm">
      <div class="flex items-center gap-2">
        <button
          type="button"
          class="rounded-md border px-3 py-1.5 text-sm font-semibold"
          :class="
            mode === 'daily'
              ? 'border-teal-600 bg-teal-50 text-teal-700'
              : 'border-slate-300 bg-white text-slate-700 hover:bg-slate-100'
          "
          @click="mode = 'daily'"
        >
          Harian
        </button>
        <button
          type="button"
          class="rounded-md border px-3 py-1.5 text-sm font-semibold"
          :class="
            mode === 'monthly'
              ? 'border-teal-600 bg-teal-50 text-teal-700'
              : 'border-slate-300 bg-white text-slate-700 hover:bg-slate-100'
          "
          @click="mode = 'monthly'"
        >
          Bulanan
        </button>
      </div>

      <div v-if="mode === 'daily'">
        <label for="laporan-tanggal" class="sr-only">Pilih tanggal</label>
        <input
          id="laporan-tanggal"
          ref="periodInput"
          v-model="selectedDate"
          type="date"
          class="rounded-md border border-slate-300 px-3 py-1.5 text-sm text-slate-900"
        />
      </div>

      <div v-else>
        <label for="laporan-bulan" class="sr-only">Pilih bulan</label>
        <input
          id="laporan-bulan"
          ref="periodInput"
          v-model="selectedMonth"
          type="month"
          class="rounded-md border border-slate-300 px-3 py-1.5 text-sm text-slate-900"
        />
      </div>
    </div>

    <div class="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-4">
      <div class="rounded-lg border border-slate-200 bg-white p-4 shadow-sm">
        <div class="text-xs font-medium text-slate-500">Jumlah Transaksi</div>
        <div class="mt-1 text-2xl font-bold text-slate-900">{{ totalTransactions }}</div>
      </div>

      <div class="rounded-lg border border-slate-200 bg-white p-4 shadow-sm">
        <div class="text-xs font-medium text-slate-500">Total Omzet</div>
        <div class="mt-1 text-2xl font-bold text-slate-900">{{ formatCurrency(totalOmzet) }}</div>
      </div>

      <div class="rounded-lg border border-slate-200 bg-white p-4 shadow-sm">
        <div class="text-xs font-medium text-slate-500">Total Modal (HPP)</div>
        <div class="mt-1 text-2xl font-bold text-slate-700">{{ formatCurrency(totalCost) }}</div>
      </div>

      <div class="rounded-lg border border-emerald-200 bg-emerald-50 p-4 shadow-sm">
        <div class="text-xs font-medium text-emerald-800">Laba Kotor</div>
        <div class="mt-1 text-2xl font-bold text-emerald-700">
          {{ formatCurrency(grossProfit) }}
        </div>
      </div>
    </div>

    <!-- Ringkasan Per Metode Pembayaran -->
    <div class="space-y-2">
      <h3 class="text-base font-bold text-slate-900">Ringkasan Per Metode Pembayaran</h3>
      <div class="grid grid-cols-1 gap-3 sm:grid-cols-3">
        <div
          v-if="paymentMethodSummary.length === 0"
          class="col-span-full rounded-lg border border-slate-200 bg-white p-4 text-center text-xs text-slate-500 shadow-sm"
        >
          Belum ada transaksi pada periode ini.
        </div>
        <div
          v-for="pm in paymentMethodSummary"
          v-else
          :key="pm.code"
          class="rounded-lg border border-slate-200 bg-white p-4 shadow-sm"
        >
          <div class="flex items-center justify-between">
            <span class="text-xs font-semibold uppercase text-slate-600">{{ pm.label }}</span>
            <span class="rounded-full bg-teal-50 px-2 py-0.5 text-[11px] font-semibold text-teal-800">
              {{ pm.count }} trx
            </span>
          </div>
          <div class="mt-1 text-lg font-extrabold text-slate-900">
            {{ formatCurrency(pm.total) }}
          </div>
        </div>
      </div>
    </div>

    <div v-if="mode === 'monthly'" class="space-y-2">
      <h3 class="text-base font-bold text-slate-900">Rekap Penjualan Per Hari</h3>
      <div class="overflow-hidden rounded-lg border border-slate-200 bg-white shadow-sm">
        <table class="min-w-full divide-y divide-slate-200 text-sm">
          <thead class="bg-slate-100 text-xs font-semibold uppercase text-slate-700">
            <tr>
              <th class="px-4 py-2.5 text-left">Tanggal</th>
              <th class="px-4 py-2.5 text-right">Transaksi</th>
              <th class="px-4 py-2.5 text-right">Omzet</th>
              <th class="px-4 py-2.5 text-right">Laba Kotor</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-200 bg-white">
            <tr v-if="dailyBreakdown.length === 0">
              <td colspan="4" class="px-4 py-6 text-center text-xs text-slate-500">
                Belum ada transaksi di bulan ini.
              </td>
            </tr>
            <tr v-for="d in dailyBreakdown" v-else :key="d.date">
              <td class="px-4 py-2 text-slate-900">{{ d.date }}</td>
              <td class="px-4 py-2 text-right text-slate-700">{{ d.count }}</td>
              <td class="px-4 py-2 text-right font-semibold text-slate-900">
                {{ formatCurrency(d.revenue) }}
              </td>
              <td class="px-4 py-2 text-right font-semibold text-emerald-700">
                {{ formatCurrency(d.profit) }}
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>

    <div class="space-y-2">
      <h3 class="text-base font-bold text-slate-900">Produk Terlaris</h3>
      <div class="overflow-hidden rounded-lg border border-slate-200 bg-white shadow-sm">
        <table class="min-w-full divide-y divide-slate-200 text-sm">
          <thead class="bg-slate-100 text-xs font-semibold uppercase text-slate-700">
            <tr>
              <th class="px-4 py-2.5 text-left">Kode</th>
              <th class="px-4 py-2.5 text-left">Nama Produk</th>
              <th class="px-4 py-2.5 text-right">Qty Terjual</th>
              <th class="px-4 py-2.5 text-right">Omzet</th>
              <th class="px-4 py-2.5 text-right">Laba Kotor</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-200 bg-white">
            <tr v-if="topProducts.length === 0">
              <td colspan="5" class="px-4 py-6 text-center text-xs text-slate-500">
                Belum ada data penjualan pada periode ini.
              </td>
            </tr>
            <tr v-for="p in topProducts" v-else :key="p.productId">
              <td class="px-4 py-2 font-mono text-xs text-slate-600">{{ p.code }}</td>
              <td class="px-4 py-2 font-medium text-slate-900">{{ p.name }}</td>
              <td class="px-4 py-2 text-right font-semibold text-slate-900">
                {{ p.qty }} {{ p.unit }}
              </td>
              <td class="px-4 py-2 text-right text-slate-800">{{ formatCurrency(p.revenue) }}</td>
              <td class="px-4 py-2 text-right font-semibold text-emerald-700">
                {{ formatCurrency(p.profit) }}
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>

    <div class="space-y-3 rounded-lg border border-slate-200 bg-white p-5 shadow-sm">
      <div class="flex flex-wrap items-center justify-between gap-3">
        <div>
          <h3 class="text-base font-bold text-slate-900">Backup Data (Export CSV Semua Tabel)</h3>
          <p class="text-xs text-slate-600">
            Seluruh data diambil per halaman agar tidak terpotong batas baris Supabase.
          </p>
        </div>

        <button
          type="button"
          :disabled="exportingAll || Boolean(exportingTable)"
          class="rounded-md bg-teal-600 px-4 py-2 text-sm font-semibold text-white hover:bg-teal-700 disabled:opacity-50"
          @click="handleExportAll"
        >
          {{ exportingAll ? 'Mengunduh Semua...' : 'Backup Semua Tabel (.csv)' }}
        </button>
      </div>

      <div class="grid grid-cols-1 gap-2 sm:grid-cols-2 lg:grid-cols-3">
        <button
          v-for="def in BACKUP_TABLES"
          :key="def.table"
          type="button"
          :disabled="exportingAll || Boolean(exportingTable)"
          class="flex items-center justify-between rounded-md border border-slate-200 bg-slate-50 px-3 py-2 text-left text-xs font-medium text-slate-800 hover:bg-slate-100 disabled:opacity-50"
          @click="handleExportTable(def)"
        >
          <span>{{ def.label }} (<code>{{ def.table }}</code>)</span>
          <span class="text-teal-700">
            {{ exportingTable === def.table ? 'Proses...' : 'Unduh' }}
          </span>
        </button>
      </div>
    </div>
  </section>
</template>

