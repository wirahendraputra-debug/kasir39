<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import { useRouter } from 'vue-router'
import BaseModal from '@/components/BaseModal.vue'
import DataTable, { type TableColumn } from '@/components/DataTable.vue'
import MobilePayablesPanel from '@/components/mobile/MobilePayablesPanel.vue'
import { useDevice } from '@/composables/useDevice'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import type {
  PayableStatus,
  PayableSummary,
  PurchaseBalance,
  PurchaseItemSummary,
  PurchasePaymentHistoryItem,
  Supplier,
  SupplierPayableSummary,
} from '@/types/logistics'

type ViewMode = 'receipts' | 'suppliers'
type StatusFilter = 'all' | 'unpaid' | PayableStatus

const PAGE_SIZE = 20

const receiptColumns: TableColumn[] = [
  { key: 'date', label: 'Tgl Terima', width: 'w-28' },
  { key: 'purchase_id', label: 'No. Nota', width: 'w-28' },
  { key: 'supplier_invoice_no', label: 'No. Faktur', width: 'w-32' },
  { key: 'supplier_name', label: 'Supplier' },
  { key: 'total', label: 'Total', width: 'w-28', align: 'right' },
  { key: 'paid', label: 'Terbayar', width: 'w-28', align: 'right' },
  { key: 'outstanding', label: 'Sisa', width: 'w-28', align: 'right' },
  { key: 'due_date', label: 'Jatuh Tempo', width: 'w-28' },
  { key: 'status', label: 'Status', width: 'w-32', align: 'center' },
]

const supplierSummaryColumns: TableColumn[] = [
  { key: 'supplier_name', label: 'Supplier' },
  { key: 'unpaid_count', label: 'Nota Belum Lunas', width: 'w-36', align: 'right' },
  { key: 'nearest_due_date', label: 'Jatuh Tempo Terdekat', width: 'w-40' },
  { key: 'overdue_outstanding', label: 'Lewat Tempo', width: 'w-36', align: 'right' },
  { key: 'total_outstanding', label: 'Total Sisa Hutang', width: 'w-40', align: 'right' },
]

const router = useRouter()
const { isMobile } = useDevice()
const { showToast } = useToast()
const viewMode = ref<ViewMode>('receipts')

// Ringkasan atas
const summary = ref<PayableSummary>({
  total_outstanding: 0,
  overdue_outstanding: 0,
  due_next_7_days: 0,
})
const loadingSummary = ref(false)

// Filter & pagination (Per Penerimaan)
const suppliers = ref<Supplier[]>([])
const supplierFilter = ref<string>('all') // 'all' | 'none' | uuid
const statusFilter = ref<StatusFilter>('unpaid')
const dueDateFrom = ref('')
const dueDateTo = ref('')
const invoiceSearch = ref('')
const currentPage = ref(1)
const totalReceipts = ref(0)
const receipts = ref<(PurchaseBalance & { id: string })[]>([])
const loadingReceipts = ref(false)
const selectedReceiptIndex = ref(0)
const searchInput = ref<HTMLInputElement | null>(null)
let searchTimer: ReturnType<typeof setTimeout> | null = null

// Per Supplier
const supplierSummaries = ref<(SupplierPayableSummary & { id: string })[]>([])
const loadingSupplierSummaries = ref(false)
const selectedSupplierIndex = ref(0)

// Modal detail penerimaan
const detailModalOpen = ref(false)
const detailRow = ref<PurchaseBalance | null>(null)
const detailItems = ref<PurchaseItemSummary[]>([])
const detailPayments = ref<PurchasePaymentHistoryItem[]>([])
const loadingDetail = ref(false)

const totalPages = computed(() => Math.max(1, Math.ceil(totalReceipts.value / PAGE_SIZE)))

const filteredSupplierSummaries = computed(() => {
  const kw = invoiceSearch.value.trim().toLowerCase()
  if (!kw) return supplierSummaries.value
  return supplierSummaries.value.filter((s) => s.supplier_name.toLowerCase().includes(kw))
})

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(Number(value || 0))
}

function formatShortNota(id: string): string {
  return `#${id.slice(0, 8).toUpperCase()}`
}

function statusBadge(status: PayableStatus): { label: string; badgeClass: string } {
  switch (status) {
    case 'lunas':
      return { label: 'Lunas', badgeClass: 'bg-emerald-100 text-emerald-800 border-emerald-200' }
    case 'sebagian':
      return { label: 'Sebagian', badgeClass: 'bg-sky-100 text-sky-800 border-sky-200' }
    case 'lewat_tempo':
      return {
        label: 'Lewat Tempo',
        badgeClass: 'bg-red-100 text-red-800 border-red-200 font-semibold',
      }
    case 'belum_bayar':
    default:
      return { label: 'Belum Bayar', badgeClass: 'bg-amber-100 text-amber-800 border-amber-200' }
  }
}

async function fetchSuppliers() {
  try {
    const { data, error } = await supabase
      .from('suppliers')
      .select('id, name, phone, address, payment_term_days, is_active, created_at')
      .order('name', { ascending: true })
    if (error) {
      showToast('Gagal memuat daftar supplier.', 'error')
      return
    }
    suppliers.value = data ?? []
  } catch {
    showToast('Gagal terhubung ke server saat memuat supplier.', 'error')
  }
}

async function fetchSummary() {
  loadingSummary.value = true
  try {
    const { data, error } = await supabase.rpc('get_payable_summary')
    if (error) {
      showToast('Gagal memuat ringkasan hutang.', 'error')
      return
    }
    const res = (data ?? {}) as Partial<PayableSummary>
    summary.value = {
      total_outstanding: Number(res.total_outstanding ?? 0),
      overdue_outstanding: Number(res.overdue_outstanding ?? 0),
      due_next_7_days: Number(res.due_next_7_days ?? 0),
    }
  } catch {
    showToast('Gagal terhubung ke server saat memuat ringkasan.', 'error')
  } finally {
    loadingSummary.value = false
  }
}

async function fetchReceipts() {
  loadingReceipts.value = true
  try {
    let query = supabase
      .from('purchase_balances')
      .select(
        'purchase_id, owner_id, supplier_id, supplier_name, date, due_date, supplier_invoice_no, note, total, paid, outstanding, status, created_at',
        { count: 'exact' }
      )

    if (supplierFilter.value === 'none') {
      query = query.is('supplier_id', null)
    } else if (supplierFilter.value !== 'all') {
      query = query.eq('supplier_id', supplierFilter.value)
    }

    if (statusFilter.value === 'unpaid') {
      query = query.in('status', ['belum_bayar', 'sebagian', 'lewat_tempo'])
    } else if (statusFilter.value !== 'all') {
      query = query.eq('status', statusFilter.value)
    }

    if (dueDateFrom.value) {
      query = query.gte('due_date', dueDateFrom.value)
    }
    if (dueDateTo.value) {
      query = query.lte('due_date', dueDateTo.value)
    }

    const kw = invoiceSearch.value.trim()
    if (kw) {
      query = query.ilike('supplier_invoice_no', `%${kw}%`)
    }

    const from = (currentPage.value - 1) * PAGE_SIZE
    const to = from + PAGE_SIZE - 1

    const { data, count, error } = await query
      .order('due_date', { ascending: true })
      .order('created_at', { ascending: false })
      .range(from, to)

    if (error) {
      showToast('Gagal memuat daftar hutang.', 'error')
      return
    }

    receipts.value = (data ?? []).map((row) => ({
      ...row,
      id: row.purchase_id,
      total: Number(row.total),
      paid: Number(row.paid),
      outstanding: Number(row.outstanding),
    })) as (PurchaseBalance & { id: string })[]
    totalReceipts.value = count ?? 0
    selectedReceiptIndex.value = receipts.value.length > 0 ? 0 : -1
  } catch {
    showToast('Gagal terhubung ke server saat memuat daftar hutang.', 'error')
  } finally {
    loadingReceipts.value = false
  }
}

async function fetchSupplierSummaries() {
  loadingSupplierSummaries.value = true
  try {
    const { data, error } = await supabase.rpc('get_supplier_payables_summary')
    if (error) {
      showToast('Gagal memuat ringkasan hutang per supplier.', 'error')
      return
    }
    supplierSummaries.value = (data ?? []).map((row: SupplierPayableSummary) => ({
      ...row,
      id: row.supplier_id ?? 'none',
      unpaid_count: Number(row.unpaid_count),
      total_outstanding: Number(row.total_outstanding),
      overdue_outstanding: Number(row.overdue_outstanding),
    }))
    selectedSupplierIndex.value = supplierSummaries.value.length > 0 ? 0 : -1
  } catch {
    showToast('Gagal terhubung ke server saat memuat ringkasan per supplier.', 'error')
  } finally {
    loadingSupplierSummaries.value = false
  }
}

async function openReceiptDetail(row: PurchaseBalance) {
  detailRow.value = row
  detailItems.value = []
  detailPayments.value = []
  detailModalOpen.value = true
  loadingDetail.value = true
  try {
    const [{ data, error }, { data: payData }] = await Promise.all([
      supabase
        .from('purchase_items')
        .select('id, product_id, qty, buy_price, products(code, name, unit)')
        .eq('purchase_id', row.purchase_id),
      supabase
        .from('supplier_payment_allocations')
        .select(
          'id, amount, supplier_payments(id, number, paid_at, method, total_amount, reference, note, status, void_reason)'
        )
        .eq('purchase_id', row.purchase_id),
    ])

    if (error) {
      showToast('Gagal memuat detail item penerimaan.', 'error')
      return
    }

    detailItems.value = (data ?? []).map((item) => ({
      ...item,
      qty: Number(item.qty),
      buy_price: Number(item.buy_price),
      products: Array.isArray(item.products) ? (item.products[0] ?? null) : item.products,
    }))

    detailPayments.value = (payData ?? [])
      .map((pRow) => {
        const p = Array.isArray(pRow.supplier_payments)
          ? pRow.supplier_payments[0]
          : pRow.supplier_payments
        if (!p) return null
        return {
          allocation_id: pRow.id,
          amount: Number(pRow.amount),
          payment: p,
        }
      })
      .filter((x): x is PurchasePaymentHistoryItem => x !== null)
  } catch {
    showToast('Gagal terhubung ke server saat memuat detail item.', 'error')
  } finally {
    loadingDetail.value = false
  }
}

function goToPayReceipt(row: PurchaseBalance) {
  void router.push({
    path: '/bayar-hutang',
    query: {
      supplier_id: row.supplier_id ?? 'none',
      purchase_id: row.purchase_id,
    },
  })
}

function openSupplierUnpaidReceipts(row: SupplierPayableSummary) {
  supplierFilter.value = row.supplier_id ?? 'none'
  statusFilter.value = 'unpaid'
  dueDateFrom.value = ''
  dueDateTo.value = ''
  invoiceSearch.value = ''
  currentPage.value = 1
  viewMode.value = 'receipts'
  void fetchReceipts()
}

function switchMode(mode: ViewMode) {
  viewMode.value = mode
  if (mode === 'suppliers') {
    void fetchSupplierSummaries()
  } else {
    void fetchReceipts()
  }
}

function resetFilters() {
  supplierFilter.value = 'all'
  statusFilter.value = 'unpaid'
  dueDateFrom.value = ''
  dueDateTo.value = ''
  invoiceSearch.value = ''
  currentPage.value = 1
  void fetchReceipts()
}

function goToPage(page: number) {
  if (page < 1 || page > totalPages.value || page === currentPage.value) return
  currentPage.value = page
  void fetchReceipts()
}

function moveSelection(delta: number) {
  if (viewMode.value === 'receipts') {
    const count = receipts.value.length
    if (count === 0) return
    if (selectedReceiptIndex.value < 0) {
      selectedReceiptIndex.value = 0
      return
    }
    const next = selectedReceiptIndex.value + delta
    if (next >= 0 && next < count) {
      selectedReceiptIndex.value = next
    }
  } else {
    const count = filteredSupplierSummaries.value.length
    if (count === 0) return
    if (selectedSupplierIndex.value < 0) {
      selectedSupplierIndex.value = 0
      return
    }
    const next = selectedSupplierIndex.value + delta
    if (next >= 0 && next < count) {
      selectedSupplierIndex.value = next
    }
  }
}

watch([supplierFilter, statusFilter, dueDateFrom, dueDateTo], () => {
  if (viewMode.value !== 'receipts') return
  currentPage.value = 1
  void fetchReceipts()
})

watch(invoiceSearch, () => {
  if (viewMode.value !== 'receipts') return
  if (searchTimer) clearTimeout(searchTimer)
  searchTimer = setTimeout(() => {
    currentPage.value = 1
    void fetchReceipts()
  }, 250)
})

useKeyboardShortcuts(
  [
    {
      key: 'F4',
      label: 'Cari Faktur',
      handler: () => {
        if (!detailModalOpen.value) {
          searchInput.value?.focus()
          searchInput.value?.select()
        }
      },
    },
    {
      key: 'F2',
      label: 'Ganti Tampilan',
      handler: () => {
        if (!detailModalOpen.value) {
          switchMode(viewMode.value === 'receipts' ? 'suppliers' : 'receipts')
        }
      },
    },
    {
      key: 'ArrowUp',
      label: 'Pilih Baris',
      handler: () => {
        if (!detailModalOpen.value) moveSelection(-1)
      },
    },
    {
      key: 'ArrowDown',
      label: 'Pilih Baris',
      allowInInput: true,
      handler: () => {
        if (!detailModalOpen.value) moveSelection(1)
      },
    },
    {
      key: 'ArrowLeft',
      label: 'Halaman Sebelumnya',
      handler: () => {
        if (!detailModalOpen.value && viewMode.value === 'receipts') {
          goToPage(currentPage.value - 1)
        }
      },
    },
    {
      key: 'ArrowRight',
      label: 'Halaman Berikutnya',
      handler: () => {
        if (!detailModalOpen.value && viewMode.value === 'receipts') {
          goToPage(currentPage.value + 1)
        }
      },
    },
    {
      key: 'F3',
      label: 'Bayar Nota',
      handler: () => {
        if (!detailModalOpen.value && viewMode.value === 'receipts') {
          const row = receipts.value[selectedReceiptIndex.value]
          if (row && row.outstanding > 0) goToPayReceipt(row)
        }
      },
    },
    {
      key: 'Enter',
      label: 'Detail / Buka',
      handler: () => {
        if (detailModalOpen.value) return
        if (viewMode.value === 'receipts') {
          const row = receipts.value[selectedReceiptIndex.value]
          if (row) void openReceiptDetail(row)
        } else {
          const row = filteredSupplierSummaries.value[selectedSupplierIndex.value]
          if (row) openSupplierUnpaidReceipts(row)
        }
      },
    },
    {
      key: 'Escape',
      label: 'Tutup / Reset',
      allowInInput: true,
      handler: () => {
        if (detailModalOpen.value) {
          detailModalOpen.value = false
          return
        }
        if (viewMode.value === 'receipts' && supplierFilter.value !== 'all') {
          supplierFilter.value = 'all'
        }
      },
    },
  ],
  [
    {
      keys: 'F4',
      label: 'Cari Faktur / Supplier',
      action: () => {
        searchInput.value?.focus()
        searchInput.value?.select()
      },
    },
    {
      keys: 'F2',
      label: 'Ganti Mode Tampilan',
      action: () => switchMode(viewMode.value === 'receipts' ? 'suppliers' : 'receipts'),
    },
    { keys: '↑ / ↓', label: 'Pilih Baris' },
    { keys: 'Enter', label: 'Detail / Buka Belum Lunas' },
    { keys: 'F3', label: 'Bayar Nota Terpilih' },
    { keys: '← / →', label: 'Halaman' },
    { keys: 'Esc', label: 'Tutup / Reset' },
  ]
)

onMounted(async () => {
  searchInput.value?.focus()
  await Promise.all([fetchSuppliers(), fetchSummary(), fetchReceipts(), fetchSupplierSummaries()])
})
</script>

<template>
  <MobilePayablesPanel v-if="isMobile" />
  <div v-else class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Hutang Supplier</h2>
        <p class="text-xs text-slate-600">
          Pantau sisa hutang pembelian, jatuh tempo terdekat, dan rekap per supplier.
        </p>
      </div>

      <div class="inline-flex rounded-lg border border-slate-200 bg-white p-1 shadow-sm">
        <button
          type="button"
          class="rounded-md px-3 py-1.5 text-xs font-semibold transition-colors"
          :class="
            viewMode === 'receipts'
              ? 'bg-teal-600 text-white'
              : 'text-slate-700 hover:bg-slate-100'
          "
          @click="switchMode('receipts')"
        >
          Per Penerimaan
        </button>
        <button
          type="button"
          class="rounded-md px-3 py-1.5 text-xs font-semibold transition-colors"
          :class="
            viewMode === 'suppliers'
              ? 'bg-teal-600 text-white'
              : 'text-slate-700 hover:bg-slate-100'
          "
          @click="switchMode('suppliers')"
        >
          Per Supplier (F2)
        </button>
      </div>
    </div>

    <!-- Ringkasan di atas -->
    <div class="grid grid-cols-1 gap-3 sm:grid-cols-3">
      <div class="rounded-lg border border-slate-200 bg-white p-4 shadow-sm">
        <p class="text-xs font-medium text-slate-500">Total Hutang</p>
        <p class="mt-1 text-xl font-bold text-slate-900">
          {{ loadingSummary ? '...' : formatCurrency(summary.total_outstanding) }}
        </p>
      </div>

      <div class="rounded-lg border border-red-200 bg-red-50/70 p-4 shadow-sm">
        <p class="text-xs font-medium text-red-700">Total Lewat Tempo</p>
        <p class="mt-1 text-xl font-bold text-red-800">
          {{ loadingSummary ? '...' : formatCurrency(summary.overdue_outstanding) }}
        </p>
      </div>

      <div class="rounded-lg border border-amber-200 bg-amber-50/70 p-4 shadow-sm">
        <p class="text-xs font-medium text-amber-800">Jatuh Tempo 7 Hari ke Depan</p>
        <p class="mt-1 text-xl font-bold text-amber-900">
          {{ loadingSummary ? '...' : formatCurrency(summary.due_next_7_days) }}
        </p>
      </div>
    </div>

    <!-- Filter bar -->
    <div class="rounded-lg border border-slate-200 bg-white p-4 shadow-sm">
      <div
        v-if="viewMode === 'receipts'"
        class="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-6"
      >
        <div class="lg:col-span-2">
          <label for="cari-faktur-hutang" class="block text-xs font-medium text-slate-700">
            Cari No. Faktur Supplier (F4)
          </label>
          <input
            id="cari-faktur-hutang"
            ref="searchInput"
            v-model="invoiceSearch"
            type="text"
            placeholder="Ketik no. faktur supplier..."
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-1.5 text-sm text-slate-900"
          />
        </div>

        <div>
          <label for="filter-supplier-hutang" class="block text-xs font-medium text-slate-700">
            Supplier
          </label>
          <select
            id="filter-supplier-hutang"
            v-model="supplierFilter"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
          >
            <option value="all">Semua Supplier</option>
            <option value="none">Tanpa Supplier</option>
            <option v-for="sup in suppliers" :key="sup.id" :value="sup.id">
              {{ sup.name }}
            </option>
          </select>
        </div>

        <div>
          <label for="filter-status-hutang" class="block text-xs font-medium text-slate-700">
            Status
          </label>
          <select
            id="filter-status-hutang"
            v-model="statusFilter"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
          >
            <option value="unpaid">Belum Lunas</option>
            <option value="all">Semua Status</option>
            <option value="belum_bayar">Belum Bayar</option>
            <option value="sebagian">Sebagian</option>
            <option value="lewat_tempo">Lewat Tempo</option>
            <option value="lunas">Lunas</option>
          </select>
        </div>

        <div>
          <label for="filter-tempo-dari" class="block text-xs font-medium text-slate-700">
            Tempo Dari
          </label>
          <input
            id="filter-tempo-dari"
            v-model="dueDateFrom"
            type="date"
            class="mt-1 w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm text-slate-900"
          />
        </div>

        <div>
          <label for="filter-tempo-sampai" class="block text-xs font-medium text-slate-700">
            Tempo Sampai
          </label>
          <div class="mt-1 flex items-center gap-1.5">
            <input
              id="filter-tempo-sampai"
              v-model="dueDateTo"
              type="date"
              class="w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm text-slate-900"
            />
            <button
              type="button"
              title="Reset filter"
              class="shrink-0 rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100"
              @click="resetFilters"
            >
              Reset
            </button>
          </div>
        </div>
      </div>

      <div v-else class="flex flex-wrap items-center justify-between gap-3">
        <div class="w-full max-w-sm">
          <label for="cari-supplier-hutang" class="block text-xs font-medium text-slate-700">
            Cari Nama Supplier (F4)
          </label>
          <input
            id="cari-supplier-hutang"
            ref="searchInput"
            v-model="invoiceSearch"
            type="text"
            placeholder="Ketik nama supplier..."
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-1.5 text-sm text-slate-900"
          />
        </div>
        <p class="text-xs text-slate-500">
          Tekan <kbd class="rounded border border-slate-300 bg-slate-100 px-1.5 py-0.5 font-mono">Enter</kbd> pada baris supplier untuk melihat daftar penerimaan yang belum lunas.
        </p>
      </div>
    </div>

    <!-- Tabel Per Penerimaan -->
    <template v-if="viewMode === 'receipts'">
      <DataTable
        v-model:selected-index="selectedReceiptIndex"
        :columns="receiptColumns"
        :rows="receipts"
        :loading="loadingReceipts"
        empty-message="Tidak ada data hutang penerimaan yang cocok."
        @row-activate="(row) => openReceiptDetail(row)"
      >
        <template #cell-purchase_id="{ row }">
          <span class="font-mono text-xs font-semibold text-slate-700">
            {{ formatShortNota(row.purchase_id) }}
          </span>
        </template>

        <template #cell-supplier_invoice_no="{ row }">
          <span class="font-mono text-xs text-slate-800">
            {{ row.supplier_invoice_no || '-' }}
          </span>
        </template>

        <template #cell-supplier_name="{ row }">
          <span class="font-medium text-slate-900">{{ row.supplier_name }}</span>
        </template>

        <template #cell-total="{ row }">
          <span class="tabular-nums text-slate-700">{{ formatCurrency(row.total) }}</span>
        </template>

        <template #cell-paid="{ row }">
          <span class="tabular-nums text-slate-600">{{ formatCurrency(row.paid) }}</span>
        </template>

        <template #cell-outstanding="{ row }">
          <span class="font-semibold tabular-nums text-slate-900">
            {{ formatCurrency(row.outstanding) }}
          </span>
        </template>

        <template #cell-due_date="{ row }">
          <span
            class="text-xs font-medium"
            :class="row.status === 'lewat_tempo' ? 'font-bold text-red-700' : 'text-slate-700'"
          >
            {{ row.due_date }}
          </span>
        </template>

        <template #cell-status="{ row }">
          <span
            class="inline-flex items-center rounded-full border px-2.5 py-0.5 text-[11px]"
            :class="statusBadge(row.status).badgeClass"
          >
            {{ statusBadge(row.status).label }}
          </span>
        </template>

        <template #actions="{ row }">
          <button
            v-if="row.outstanding > 0"
            type="button"
            class="rounded bg-teal-600 px-2.5 py-1 text-xs font-semibold text-white hover:bg-teal-700"
            @click.stop="goToPayReceipt(row)"
          >
            Bayar
          </button>
          <span v-else class="text-xs text-slate-400">-</span>
        </template>
      </DataTable>

      <!-- Pagination server -->
      <div
        class="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-slate-200 bg-white px-4 py-2.5 text-xs text-slate-600 shadow-sm"
      >
        <span>
          Menampilkan {{ receipts.length }} dari {{ totalReceipts }} penerimaan · Halaman
          <strong>{{ currentPage }}</strong> / {{ totalPages }}
        </span>
        <div class="flex items-center gap-2">
          <button
            type="button"
            :disabled="currentPage <= 1"
            class="rounded border border-slate-300 bg-white px-3 py-1 font-medium text-slate-700 hover:bg-slate-100 disabled:cursor-not-allowed disabled:opacity-50"
            @click="goToPage(currentPage - 1)"
          >
            ← Sebelumnya
          </button>
          <button
            type="button"
            :disabled="currentPage >= totalPages"
            class="rounded border border-slate-300 bg-white px-3 py-1 font-medium text-slate-700 hover:bg-slate-100 disabled:cursor-not-allowed disabled:opacity-50"
            @click="goToPage(currentPage + 1)"
          >
            Berikutnya →
          </button>
        </div>
      </div>
    </template>

    <!-- Tabel Per Supplier -->
    <template v-else>
      <DataTable
        v-model:selected-index="selectedSupplierIndex"
        :columns="supplierSummaryColumns"
        :rows="filteredSupplierSummaries"
        :loading="loadingSupplierSummaries"
        empty-message="Tidak ada supplier dengan sisa hutang."
        @row-activate="(row) => openSupplierUnpaidReceipts(row)"
      >
        <template #cell-supplier_name="{ row }">
          <span class="font-semibold text-slate-900">{{ row.supplier_name }}</span>
        </template>

        <template #cell-unpaid_count="{ row }">
          <span class="tabular-nums font-medium text-slate-700">{{ row.unpaid_count }} nota</span>
        </template>

        <template #cell-nearest_due_date="{ row }">
          <span class="text-xs font-medium text-slate-700">
            {{ row.nearest_due_date || '-' }}
          </span>
        </template>

        <template #cell-overdue_outstanding="{ row }">
          <span
            class="tabular-nums font-semibold"
            :class="row.overdue_outstanding > 0 ? 'text-red-700' : 'text-slate-500'"
          >
            {{ formatCurrency(row.overdue_outstanding) }}
          </span>
        </template>

        <template #cell-total_outstanding="{ row }">
          <span class="tabular-nums font-bold text-slate-900">
            {{ formatCurrency(row.total_outstanding) }}
          </span>
        </template>
      </DataTable>
    </template>

    <!-- Modal Detail Penerimaan -->
    <BaseModal
      v-model="detailModalOpen"
      :title="`Detail Nota ${detailRow ? formatShortNota(detailRow.purchase_id) : ''}`"
    >
      <div v-if="detailRow" class="space-y-4 text-sm">
        <div class="grid grid-cols-2 gap-3 rounded-md bg-slate-50 p-3 text-xs">
          <div>
            <span class="text-slate-500">Supplier:</span>
            <p class="font-semibold text-slate-900">{{ detailRow.supplier_name }}</p>
          </div>
          <div>
            <span class="text-slate-500">No. Faktur Supplier:</span>
            <p class="font-mono font-semibold text-slate-900">
              {{ detailRow.supplier_invoice_no || '-' }}
            </p>
          </div>
          <div>
            <span class="text-slate-500">Tanggal Terima:</span>
            <p class="font-medium text-slate-900">{{ detailRow.date }}</p>
          </div>
          <div>
            <span class="text-slate-500">Jatuh Tempo:</span>
            <p class="font-medium text-slate-900">{{ detailRow.due_date }}</p>
          </div>
          <div>
            <span class="text-slate-500">Status:</span>
            <p class="mt-0.5">
              <span
                class="inline-flex rounded-full border px-2 py-0.5 text-[11px]"
                :class="statusBadge(detailRow.status).badgeClass"
              >
                {{ statusBadge(detailRow.status).label }}
              </span>
            </p>
          </div>
          <div>
            <span class="text-slate-500">Sisa Hutang:</span>
            <p class="font-bold text-slate-900">{{ formatCurrency(detailRow.outstanding) }}</p>
          </div>
        </div>

        <div v-if="loadingDetail" class="py-6 text-center text-xs text-slate-500">
          Memuat daftar item...
        </div>

        <div v-else class="max-h-64 overflow-auto rounded-md border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-50">
              <tr>
                <th class="px-3 py-2 text-left font-semibold text-slate-700">Produk</th>
                <th class="px-3 py-2 text-right font-semibold text-slate-700">Qty</th>
                <th class="px-3 py-2 text-right font-semibold text-slate-700">Harga Beli</th>
                <th class="px-3 py-2 text-right font-semibold text-slate-700">Subtotal</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-100 bg-white">
              <tr v-for="item in detailItems" :key="item.id">
                <td class="px-3 py-2">
                  <div class="font-medium text-slate-900">{{ item.products?.name || '-' }}</div>
                  <div class="font-mono text-[11px] text-slate-500">
                    {{ item.products?.code || '' }}
                  </div>
                </td>
                <td class="px-3 py-2 text-right tabular-nums">
                  {{ item.qty }} {{ item.products?.unit || 'pcs' }}
                </td>
                <td class="px-3 py-2 text-right tabular-nums">
                  {{ formatCurrency(item.buy_price) }}
                </td>
                <td class="px-3 py-2 text-right font-semibold tabular-nums">
                  {{ formatCurrency(item.qty * item.buy_price) }}
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <div class="space-y-1.5 border-t border-slate-200 pt-3">
          <h4 class="text-xs font-bold uppercase text-slate-600">Riwayat Pembayaran</h4>
          <p v-if="detailPayments.length === 0" class="text-xs text-slate-500">
            Belum ada pembayaran untuk nota ini.
          </p>
          <ul v-else class="divide-y divide-slate-200 rounded border border-slate-200 text-xs">
            <li
              v-for="item in detailPayments"
              :key="item.allocation_id"
              class="flex items-center justify-between px-3 py-2"
            >
              <div>
                <span class="font-mono font-semibold text-slate-900">
                  {{ item.payment.number }}
                </span>
                <span class="ml-2 text-slate-600">
                  {{ item.payment.paid_at }} · {{ item.payment.method }}
                </span>
                <span
                  v-if="item.payment.status === 'void'"
                  class="ml-2 rounded bg-red-100 px-1.5 py-0.5 text-[10px] font-semibold text-red-700"
                >
                  Batal
                </span>
              </div>
              <span
                class="font-semibold tabular-nums"
                :class="item.payment.status === 'void' ? 'text-slate-400 line-through' : 'text-slate-900'"
              >
                {{ formatCurrency(item.amount) }}
              </span>
            </li>
          </ul>
        </div>

        <div class="flex justify-end gap-2">
          <button
            v-if="detailRow.outstanding > 0"
            type="button"
            class="rounded-md bg-teal-600 px-4 py-1.5 text-xs font-semibold text-white hover:bg-teal-700"
            @click="goToPayReceipt(detailRow)"
          >
            Bayar Nota Ini
          </button>
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click="detailModalOpen = false"
          >
            Tutup (Esc)
          </button>
        </div>
      </div>
    </BaseModal>
  </div>
</template>
