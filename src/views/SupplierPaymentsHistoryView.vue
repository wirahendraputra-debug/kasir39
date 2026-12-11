<script setup lang="ts">
import { computed, nextTick, onMounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import DataTable, { type TableColumn } from '@/components/DataTable.vue'
import PaymentReceiptModal from '@/components/PaymentReceiptModal.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useOnlineStatus } from '@/composables/useOnlineStatus'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import type { Supplier, SupplierPayment, SupplierPaymentAllocation } from '@/types/logistics'

const PAGE_SIZE = 20

const columns: TableColumn[] = [
  { key: 'number', label: 'No. Bukti', width: 'w-40' },
  { key: 'paid_at', label: 'Tgl Bayar', width: 'w-28' },
  { key: 'supplier_name', label: 'Supplier' },
  { key: 'method', label: 'Metode', width: 'w-24' },
  { key: 'total_amount', label: 'Total Bayar', width: 'w-32', align: 'right' },
  { key: 'status', label: 'Status', width: 'w-28', align: 'center' },
]

const { isOnline } = useOnlineStatus()
const { showToast } = useToast()

const payments = ref<(SupplierPayment & { id: string })[]>([])
const suppliers = ref<Supplier[]>([])
const loading = ref(false)
const totalRows = ref(0)
const currentPage = ref(1)
const selectedIndex = ref(0)

// Filter
const supplierFilter = ref('all')
const dateFrom = ref('')
const dateTo = ref('')
const searchNumber = ref('')
const searchInput = ref<HTMLInputElement | null>(null)
let searchTimer: ReturnType<typeof setTimeout> | null = null

// Modal detail & cetak
const detailModalOpen = ref(false)
const selectedPayment = ref<SupplierPayment | null>(null)
const receiptModalOpen = ref(false)

// Modal void
const voidModalOpen = ref(false)
const voidReason = ref('')
const voiding = ref(false)
const voidReasonInput = ref<HTMLInputElement | null>(null)

const totalPages = computed(() => Math.max(1, Math.ceil(totalRows.value / PAGE_SIZE)))

const selectedRow = computed<SupplierPayment | null>(() => {
  if (selectedIndex.value < 0 || selectedIndex.value >= payments.value.length) return null
  return payments.value[selectedIndex.value]
})

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(Number(value || 0))
}

function methodLabel(method: string): string {
  if (method === 'tunai') return 'Tunai'
  if (method === 'transfer') return 'Transfer'
  return 'Lainnya'
}

async function fetchSuppliers() {
  try {
    const { data } = await supabase
      .from('suppliers')
      .select('id, name, phone, address, payment_term_days, is_active, created_at')
      .order('name', { ascending: true })
    suppliers.value = data ?? []
  } catch {
    // Abaikan jika gagal
  }
}

async function fetchPayments() {
  loading.value = true
  try {
    let query = supabase
      .from('supplier_payments')
      .select(
        'id, number, supplier_id, paid_at, method, total_amount, reference, note, status, void_reason, voided_at, client_request_id, created_at, suppliers(name), supplier_payment_allocations(id, payment_id, purchase_id, amount, purchases(id, date, due_date, supplier_invoice_no, total))',
        { count: 'exact' }
      )

    if (supplierFilter.value !== 'all') {
      query = query.eq('supplier_id', supplierFilter.value)
    }
    if (dateFrom.value) {
      query = query.gte('paid_at', dateFrom.value)
    }
    if (dateTo.value) {
      query = query.lte('paid_at', dateTo.value)
    }
    if (searchNumber.value.trim()) {
      query = query.ilike('number', `%${searchNumber.value.trim()}%`)
    }

    const from = (currentPage.value - 1) * PAGE_SIZE
    const to = from + PAGE_SIZE - 1

    const { data, count, error } = await query
      .order('paid_at', { ascending: false })
      .order('created_at', { ascending: false })
      .range(from, to)

    if (error) {
      showToast('Gagal memuat riwayat pembayaran supplier.', 'error')
      return
    }

    payments.value = (data ?? []).map((row) => ({
      ...row,
      total_amount: Number(row.total_amount),
      suppliers: Array.isArray(row.suppliers) ? (row.suppliers[0] ?? null) : row.suppliers,
      supplier_payment_allocations: (row.supplier_payment_allocations ?? []).map((a) => ({
        ...a,
        amount: Number(a.amount),
        purchases: Array.isArray(a.purchases) ? (a.purchases[0] ?? null) : a.purchases,
      })) as SupplierPaymentAllocation[],
    })) as (SupplierPayment & { id: string })[]
    totalRows.value = count ?? 0
    selectedIndex.value = payments.value.length > 0 ? 0 : -1
  } catch {
    showToast('Gagal terhubung ke server saat memuat riwayat pembayaran.', 'error')
  } finally {
    loading.value = false
  }
}

function openDetail(row: SupplierPayment) {
  selectedPayment.value = row
  detailModalOpen.value = true
}

function openReceipt(row: SupplierPayment) {
  selectedPayment.value = row
  receiptModalOpen.value = true
}

function openVoidModal(row: SupplierPayment) {
  if (!isOnline.value) {
    showToast('Koneksi internet terputus. Pembatalan pembayaran hanya bisa dilakukan saat online.', 'error')
    return
  }
  if (row.status === 'void') {
    showToast('Pembayaran ini sudah dibatalkan sebelumnya.', 'error')
    return
  }
  selectedPayment.value = row
  voidReason.value = ''
  voidModalOpen.value = true
  nextTick(() => voidReasonInput.value?.focus())
}

async function confirmVoid() {
  if (!selectedPayment.value || voiding.value) return
  if (!isOnline.value) {
    showToast('Koneksi internet terputus. Pembatalan hanya tersedia saat online.', 'error')
    return
  }
  const reason = voidReason.value.trim()
  if (!reason) {
    showToast('Alasan pembatalan wajib diisi.', 'error')
    voidReasonInput.value?.focus()
    return
  }

  voiding.value = true
  try {
    const { error } = await supabase.rpc('void_supplier_payment', {
      p_payment_id: selectedPayment.value.id,
      p_reason: reason,
    })

    if (error) {
      showToast(error.message || 'Gagal membatalkan pembayaran.', 'error')
      return
    }

    showToast(`Pembayaran ${selectedPayment.value.number} berhasil dibatalkan.`, 'success')
    voidModalOpen.value = false
    detailModalOpen.value = false
    await fetchPayments()
  } catch {
    showToast('Gagal terhubung ke server saat membatalkan pembayaran.', 'error')
  } finally {
    voiding.value = false
  }
}

function resetFilters() {
  supplierFilter.value = 'all'
  dateFrom.value = ''
  dateTo.value = ''
  searchNumber.value = ''
  currentPage.value = 1
  void fetchPayments()
}

function goToPage(page: number) {
  if (page < 1 || page > totalPages.value || page === currentPage.value) return
  currentPage.value = page
  void fetchPayments()
}

watch([supplierFilter, dateFrom, dateTo], () => {
  currentPage.value = 1
  void fetchPayments()
})

watch(searchNumber, () => {
  if (searchTimer) clearTimeout(searchTimer)
  searchTimer = setTimeout(() => {
    currentPage.value = 1
    void fetchPayments()
  }, 250)
})

const isAnyModalOpen = computed(
  () => detailModalOpen.value || receiptModalOpen.value || voidModalOpen.value
)

useKeyboardShortcuts(
  [
    {
      key: 'F4',
      label: 'Cari Bukti',
      handler: () => {
        if (!isAnyModalOpen.value) {
          searchInput.value?.focus()
          searchInput.value?.select()
        }
      },
    },
    {
      key: 'ArrowUp',
      label: 'Pilih Baris',
      handler: () => {
        if (!isAnyModalOpen.value && selectedIndex.value > 0) selectedIndex.value--
      },
    },
    {
      key: 'ArrowDown',
      label: 'Pilih Baris',
      allowInInput: true,
      handler: () => {
        if (!isAnyModalOpen.value && selectedIndex.value < payments.value.length - 1) {
          selectedIndex.value++
        }
      },
    },
    {
      key: 'ArrowLeft',
      label: 'Halaman Sebelumnya',
      handler: () => {
        if (!isAnyModalOpen.value) goToPage(currentPage.value - 1)
      },
    },
    {
      key: 'ArrowRight',
      label: 'Halaman Berikutnya',
      handler: () => {
        if (!isAnyModalOpen.value) goToPage(currentPage.value + 1)
      },
    },
    {
      key: 'Enter',
      label: 'Lihat Detail',
      handler: () => {
        if (!isAnyModalOpen.value && selectedRow.value) {
          openDetail(selectedRow.value)
        }
      },
    },
    {
      key: 'Delete',
      label: 'Batalkan Pembayaran',
      handler: () => {
        if (!isAnyModalOpen.value && selectedRow.value) {
          openVoidModal(selectedRow.value)
        }
      },
    },
    {
      key: 'Escape',
      label: 'Tutup',
      allowInInput: true,
      handler: () => {
        if (voidModalOpen.value) voidModalOpen.value = false
        else if (receiptModalOpen.value) receiptModalOpen.value = false
        else if (detailModalOpen.value) detailModalOpen.value = false
      },
    },
  ],
  [
    { keys: 'F4', label: 'Cari No. Bukti' },
    { keys: '↑ / ↓', label: 'Pilih Baris' },
    { keys: 'Enter', label: 'Detail Alokasi' },
    { keys: 'Del', label: 'Batalkan' },
    { keys: '← / →', label: 'Halaman' },
    { keys: 'Esc', label: 'Tutup' },
  ]
)

onMounted(async () => {
  searchInput.value?.focus()
  await Promise.all([fetchSuppliers(), fetchPayments()])
})
</script>

<template>
  <div class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Riwayat Pembayaran Supplier</h2>
        <p class="text-xs text-slate-600">
          Lihat bukti bayar, rincian alokasi per nota, cetak bukti, atau batalkan pembayaran.
        </p>
      </div>
    </div>

    <div
      v-if="!isOnline"
      role="alert"
      class="rounded-lg border border-amber-300 bg-amber-50 px-4 py-2.5 text-xs font-medium text-amber-800"
    >
      Sedang Offline — Riwayat dan pembatalan pembayaran hutang hanya tersedia saat online.
    </div>

    <div class="grid grid-cols-1 gap-3 rounded-lg border border-slate-200 bg-white p-4 shadow-sm sm:grid-cols-2 lg:grid-cols-5">
      <div class="lg:col-span-2">
        <label for="cari-bukti-bayar" class="block text-xs font-medium text-slate-700">
          Cari No. Bukti (F4)
        </label>
        <input
          id="cari-bukti-bayar"
          ref="searchInput"
          v-model="searchNumber"
          type="text"
          placeholder="Contoh: BYR-20261211-0001"
          class="mt-1 w-full rounded-md border border-slate-300 px-3 py-1.5 text-sm text-slate-900"
        />
      </div>

      <div>
        <label for="filter-supplier-bayar" class="block text-xs font-medium text-slate-700">
          Supplier
        </label>
        <select
          id="filter-supplier-bayar"
          v-model="supplierFilter"
          class="mt-1 w-full rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
        >
          <option value="all">Semua Supplier</option>
          <option v-for="sup in suppliers" :key="sup.id" :value="sup.id">
            {{ sup.name }}
          </option>
        </select>
      </div>

      <div>
        <label for="filter-bayar-dari" class="block text-xs font-medium text-slate-700">
          Dari Tanggal
        </label>
        <input
          id="filter-bayar-dari"
          v-model="dateFrom"
          type="date"
          class="mt-1 w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm text-slate-900"
        />
      </div>

      <div>
        <label for="filter-bayar-sampai" class="block text-xs font-medium text-slate-700">
          Sampai Tanggal
        </label>
        <div class="mt-1 flex items-center gap-1.5">
          <input
            id="filter-bayar-sampai"
            v-model="dateTo"
            type="date"
            class="w-full rounded-md border border-slate-300 px-2.5 py-1.5 text-sm text-slate-900"
          />
          <button
            type="button"
            class="shrink-0 rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click="resetFilters"
          >
            Reset
          </button>
        </div>
      </div>
    </div>

    <DataTable
      v-model:selected-index="selectedIndex"
      :columns="columns"
      :rows="payments"
      :loading="loading"
      empty-message="Belum ada riwayat pembayaran supplier."
      @row-activate="(row) => openDetail(row)"
    >
      <template #cell-number="{ row }">
        <span class="font-mono text-xs font-semibold text-slate-900">{{ row.number }}</span>
      </template>

      <template #cell-supplier_name="{ row }">
        <span class="font-medium text-slate-900">{{ row.suppliers?.name || 'Tanpa Supplier' }}</span>
      </template>

      <template #cell-method="{ row }">
        <span class="text-xs text-slate-700">{{ methodLabel(row.method) }}</span>
      </template>

      <template #cell-total_amount="{ row }">
        <span class="font-semibold tabular-nums text-slate-900">
          {{ formatCurrency(row.total_amount) }}
        </span>
      </template>

      <template #cell-status="{ row }">
        <span
          class="inline-flex rounded-full border px-2 py-0.5 text-[11px] font-medium"
          :class="
            row.status === 'active'
              ? 'border-emerald-200 bg-emerald-100 text-emerald-800'
              : 'border-red-200 bg-red-100 text-red-800'
          "
        >
          {{ row.status === 'active' ? 'Aktif' : 'Batal (Void)' }}
        </span>
      </template>

      <template #actions="{ row }">
        <div class="inline-flex items-center gap-1.5">
          <button
            type="button"
            class="rounded border border-slate-300 bg-white px-2 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click.stop="openDetail(row)"
          >
            Detail
          </button>
          <button
            type="button"
            class="rounded border border-teal-200 bg-teal-50 px-2 py-1 text-xs font-medium text-teal-800 hover:bg-teal-100"
            @click.stop="openReceipt(row)"
          >
            Cetak
          </button>
          <button
            v-if="row.status === 'active'"
            type="button"
            class="rounded border border-red-200 bg-red-50 px-2 py-1 text-xs font-medium text-red-700 hover:bg-red-100"
            @click.stop="openVoidModal(row)"
          >
            Batalkan
          </button>
        </div>
      </template>
    </DataTable>

    <div
      class="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-slate-200 bg-white px-4 py-2.5 text-xs text-slate-600 shadow-sm"
    >
      <span>
        Menampilkan {{ payments.length }} dari {{ totalRows }} pembayaran · Halaman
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

    <!-- Modal Detail Pembayaran -->
    <BaseModal
      v-model="detailModalOpen"
      :title="`Detail Pembayaran ${selectedPayment?.number || ''}`"
    >
      <div v-if="selectedPayment" class="space-y-4 text-sm">
        <div class="grid grid-cols-2 gap-3 rounded-md bg-slate-50 p-3 text-xs">
          <div>
            <span class="text-slate-500">Supplier:</span>
            <p class="font-semibold text-slate-900">
              {{ selectedPayment.suppliers?.name || 'Tanpa Supplier' }}
            </p>
          </div>
          <div>
            <span class="text-slate-500">Tanggal Bayar:</span>
            <p class="font-medium text-slate-900">{{ selectedPayment.paid_at }}</p>
          </div>
          <div>
            <span class="text-slate-500">Metode & Referensi:</span>
            <p class="font-medium text-slate-900">
              {{ methodLabel(selectedPayment.method) }}
              <span v-if="selectedPayment.reference">({{ selectedPayment.reference }})</span>
            </p>
          </div>
          <div>
            <span class="text-slate-500">Total Bayar:</span>
            <p class="font-bold text-slate-900">{{ formatCurrency(selectedPayment.total_amount) }}</p>
          </div>
          <div v-if="selectedPayment.note" class="col-span-2">
            <span class="text-slate-500">Catatan:</span>
            <p class="text-slate-800">{{ selectedPayment.note }}</p>
          </div>
          <div v-if="selectedPayment.status === 'void'" class="col-span-2 rounded bg-red-50 p-2 text-red-800">
            <strong>Dibatalkan (Void):</strong> {{ selectedPayment.void_reason }}
          </div>
        </div>

        <div class="overflow-hidden rounded-md border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-50">
              <tr>
                <th class="px-3 py-2 text-left font-semibold text-slate-700">No. Nota</th>
                <th class="px-3 py-2 text-left font-semibold text-slate-700">No. Faktur</th>
                <th class="px-3 py-2 text-left font-semibold text-slate-700">Tgl Terima</th>
                <th class="px-3 py-2 text-right font-semibold text-slate-700">Dialokasikan</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-100 bg-white">
              <tr
                v-for="alloc in selectedPayment.supplier_payment_allocations ?? []"
                :key="alloc.id"
              >
                <td class="px-3 py-2 font-mono font-semibold text-slate-900">
                  #{{ alloc.purchase_id.slice(0, 8).toUpperCase() }}
                </td>
                <td class="px-3 py-2 font-mono text-slate-700">
                  {{ alloc.purchases?.supplier_invoice_no || '-' }}
                </td>
                <td class="px-3 py-2 text-slate-700">{{ alloc.purchases?.date || '-' }}</td>
                <td class="px-3 py-2 text-right font-semibold tabular-nums text-slate-900">
                  {{ formatCurrency(alloc.amount) }}
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <div class="flex justify-end gap-2">
          <button
            v-if="selectedPayment.status === 'active'"
            type="button"
            class="rounded-md border border-red-200 bg-red-50 px-3.5 py-1.5 text-xs font-semibold text-red-700 hover:bg-red-100"
            @click="openVoidModal(selectedPayment)"
          >
            Batalkan Pembayaran
          </button>
          <button
            type="button"
            class="rounded-md bg-teal-600 px-3.5 py-1.5 text-xs font-semibold text-white hover:bg-teal-700"
            @click="openReceipt(selectedPayment)"
          >
            Cetak Bukti
          </button>
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-3.5 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click="detailModalOpen = false"
          >
            Tutup (Esc)
          </button>
        </div>
      </div>
    </BaseModal>

    <!-- Modal Pembatalan -->
    <BaseModal v-model="voidModalOpen" title="Batalkan Pembayaran Supplier">
      <form class="space-y-4" @submit.prevent="confirmVoid">
        <p class="text-sm text-slate-700">
          Pembayaran <strong>{{ selectedPayment?.number }}</strong> sebesar
          <strong>{{ formatCurrency(selectedPayment?.total_amount ?? 0) }}</strong> akan ditandai
          <strong>Batal (Void)</strong> dan sisa hutang nota terkait akan kembali otomatis.
        </p>

        <div>
          <label for="alasan-void-bayar" class="block text-xs font-medium text-slate-700">
            Alasan Pembatalan (Wajib)
          </label>
          <input
            id="alasan-void-bayar"
            ref="voidReasonInput"
            v-model="voidReason"
            data-autofocus
            type="text"
            placeholder="Contoh: Salah pilih nota / nominal"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div class="flex justify-end gap-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-1.5 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="voidModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="voiding"
            class="rounded-md bg-red-600 px-4 py-1.5 text-sm font-semibold text-white hover:bg-red-700 disabled:opacity-50"
          >
            {{ voiding ? 'Membatalkan...' : 'Konfirmasi Batalkan (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>

    <PaymentReceiptModal v-model="receiptModalOpen" :payment="selectedPayment" />
  </div>
</template>

