<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import DataTable, { type TableColumn } from '@/components/DataTable.vue'
import Receipt58mmModal from '@/components/Receipt58mmModal.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { useAuthStore } from '@/stores/auth'
import type { ReceiptData, SaleRecord } from '@/types/sale'

const columns: TableColumn[] = [
  { key: 'number', label: 'No. Struk', width: 'w-44' },
  { key: 'created_at', label: 'Waktu', width: 'w-40' },
  { key: 'payment_method_code', label: 'Metode', width: 'w-28' },
  { key: 'total', label: 'Total', width: 'w-32', align: 'right' },
  { key: 'paid', label: 'Bayar', width: 'w-32', align: 'right' },
  { key: 'change', label: 'Kembali', width: 'w-28', align: 'right' },
  { key: 'status', label: 'Status', width: 'w-28', align: 'center' },
]

const PAGE_SIZE = 15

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

const sales = ref<SaleRecord[]>([])
const totalCount = ref(0)
const currentPage = ref(1)
const loading = ref(false)
const pageError = ref('')
const { showToast } = useToast()

watch(pageError, (msg) => {
  if (msg) {
    showToast(msg, 'error')
    pageError.value = ''
  }
})
const searchQuery = ref('')
const dateFrom = ref(getMakassarToday())
const dateTo = ref(getMakassarToday())
const selectedIndex = ref(0)
const searchInput = ref<HTMLInputElement | null>(null)
let searchTimer: ReturnType<typeof setTimeout> | null = null

// Modal cetak ulang struk
const receiptModalOpen = ref(false)
const activeReceipt = ref<ReceiptData | null>(null)

const authStore = useAuthStore()

// Modal pembatalan transaksi
const voidModalOpen = ref(false)
const targetSale = ref<SaleRecord | null>(null)
const voidReason = ref('')
const voidAdminPin = ref('')
const voidError = ref('')
const voiding = ref(false)

const isAnyModalOpen = computed(() => receiptModalOpen.value || voidModalOpen.value)
const totalPages = computed(() => Math.max(1, Math.ceil(totalCount.value / PAGE_SIZE)))

const selectedSale = computed<SaleRecord | null>(() => {
  if (selectedIndex.value < 0 || selectedIndex.value >= sales.value.length) {
    return null
  }
  return sales.value[selectedIndex.value]
})

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(value)
}

function formatDateTime(iso: string): string {
  return new Date(iso).toLocaleString('id-ID', {
    dateStyle: 'short',
    timeStyle: 'short',
  })
}

async function fetchSales() {
  loading.value = true
  pageError.value = ''

  const from = (currentPage.value - 1) * PAGE_SIZE
  const to = from + PAGE_SIZE - 1

  try {
    let query = supabase
      .from('sales')
      .select(
        'id, number, total, paid, change, payment_method_code, payment_reference, status, void_reason, voided_at, created_at, transaction_date, sale_items(id, product_id, qty, price, buy_price, products(code, name, unit))',
        { count: 'exact' }
      )
      .order('created_at', { ascending: false })
      .range(from, to)

    const safeKeyword = searchQuery.value.replace(/[(),]/g, ' ').trim()
    if (safeKeyword) {
      query = query.ilike('number', `%${safeKeyword}%`)
    }

    if (dateFrom.value) {
      const startIso = `${dateFrom.value}T00:00:00+08:00`
      query = query.gte('created_at', startIso)
    }

    if (dateTo.value) {
      const endIso = `${addDaysToYmd(dateTo.value, 1)}T00:00:00+08:00`
      query = query.lt('created_at', endIso)
    }

    const { data, count, error } = await query

    if (error) {
      pageError.value = 'Gagal memuat riwayat transaksi.'
      return
    }

    sales.value = (data ?? []).map((row) => ({
      ...row,
      total: Number(row.total),
      paid: Number(row.paid),
      change: Number(row.change),
      sale_items: (row.sale_items ?? []).map((item) => ({
        ...item,
        qty: Number(item.qty),
        price: Number(item.price),
        buy_price: Number(item.buy_price),
        products: Array.isArray(item.products) ? item.products[0] ?? null : item.products,
      })),
    }))
    totalCount.value = count ?? 0

    if (sales.value.length === 0) {
      selectedIndex.value = -1
    } else if (selectedIndex.value < 0 || selectedIndex.value >= sales.value.length) {
      selectedIndex.value = 0
    }
  } catch {
    pageError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    loading.value = false
  }
}

watch(searchQuery, () => {
  if (searchTimer) clearTimeout(searchTimer)
  searchTimer = setTimeout(() => {
    currentPage.value = 1
    selectedIndex.value = 0
    fetchSales()
  }, 250)
})

watch([dateFrom, dateTo], () => {
  currentPage.value = 1
  selectedIndex.value = 0
  fetchSales()
})

function goToPage(page: number) {
  if (page < 1 || page > totalPages.value || page === currentPage.value) return
  currentPage.value = page
  selectedIndex.value = 0
  fetchSales()
}

function setTodayFilter() {
  const today = getMakassarToday()
  dateFrom.value = today
  dateTo.value = today
}

function clearDateFilter() {
  dateFrom.value = ''
  dateTo.value = ''
}

function moveSelection(delta: number) {
  const count = sales.value.length
  if (count === 0) return
  if (selectedIndex.value < 0) {
    selectedIndex.value = 0
    return
  }
  const next = selectedIndex.value + delta
  if (next >= 0 && next < count) {
    selectedIndex.value = next
  }
}

function paymentMethodLabel(code?: string): string {
  if (code === 'qris') return 'QRIS'
  if (code === 'transfer') return 'Transfer Bank'
  return 'Tunai'
}

function openReceiptModal(sale: SaleRecord) {
  activeReceipt.value = {
    number: sale.number,
    createdAt: sale.created_at,
    status: sale.status,
    voidReason: sale.void_reason,
    total: sale.total,
    paid: sale.paid,
    change: sale.change,
    paymentMethodCode: sale.payment_method_code || 'tunai',
    paymentMethodName: paymentMethodLabel(sale.payment_method_code),
    paymentReference: sale.payment_reference || '',
    items: (sale.sale_items ?? []).map((item) => ({
      name: item.products?.name ?? 'Produk',
      qty: item.qty,
      unit: item.products?.unit ?? 'pcs',
      price: item.price,
      subtotal: Number((item.qty * item.price).toFixed(2)),
    })),
  }
  receiptModalOpen.value = true
}

function openVoidModal(sale: SaleRecord) {
  if (sale.status === 'void') {
    pageError.value = `Transaksi ${sale.number} sudah dibatalkan sebelumnya.`
    return
  }
  pageError.value = ''
  targetSale.value = sale
  voidReason.value = ''
  voidAdminPin.value = ''
  voidError.value = ''
  voidModalOpen.value = true
}

async function confirmVoidSale() {
  if (!targetSale.value || voiding.value) return
  voidError.value = ''

  if (!authStore.canVoidSale) {
    const pin = voidAdminPin.value.trim()
    if (!pin) {
      voidError.value = 'PIN Admin wajib diisi untuk membatalkan transaksi.'
      return
    }
  }

  voiding.value = true
  try {
    if (!authStore.canVoidSale) {
      const { error: pinErr } = await supabase.rpc('verify_admin_pin', {
        p_pin: voidAdminPin.value.trim(),
      })
      if (pinErr) {
        voidError.value = pinErr.message || 'PIN Admin salah.'
        voidAdminPin.value = ''
        return
      }
    }

    const { error } = await supabase.rpc('void_sale', {
      p_sale_id: targetSale.value.id,
      p_reason: voidReason.value.trim(),
    })

    if (error) {
      voidError.value = error.message || 'Gagal membatalkan transaksi.'
      return
    }

    voidModalOpen.value = false
    await fetchSales()
  } catch {
    voidError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    voiding.value = false
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'F4',
      label: 'Cari',
      handler: () => {
        if (!isAnyModalOpen.value) {
          searchInput.value?.focus()
          searchInput.value?.select()
        }
      },
    },
    {
      key: 'ArrowUp',
      label: 'Baris Sebelumnya',
      allowInInput: true,
      handler: () => {
        if (!isAnyModalOpen.value) moveSelection(-1)
      },
    },
    {
      key: 'ArrowDown',
      label: 'Baris Berikutnya',
      allowInInput: true,
      handler: () => {
        if (!isAnyModalOpen.value) moveSelection(1)
      },
    },
    {
      key: 'Enter',
      label: 'Cetak Ulang',
      allowInInput: true,
      handler: () => {
        if (!isAnyModalOpen.value && selectedSale.value) {
          openReceiptModal(selectedSale.value)
        }
      },
    },
    {
      key: 'Delete',
      label: 'Batalkan',
      handler: () => {
        if (!isAnyModalOpen.value && selectedSale.value) {
          openVoidModal(selectedSale.value)
        }
      },
    },
    {
      key: 'PageUp',
      label: 'Halaman Sebelumnya',
      allowInInput: true,
      handler: () => {
        if (!isAnyModalOpen.value) goToPage(currentPage.value - 1)
      },
    },
    {
      key: 'PageDown',
      label: 'Halaman Berikutnya',
      allowInInput: true,
      handler: () => {
        if (!isAnyModalOpen.value) goToPage(currentPage.value + 1)
      },
    },
    {
      key: 'Escape',
      label: 'Batal',
      handler: () => {
        if (!isAnyModalOpen.value && searchQuery.value) {
          searchQuery.value = ''
          searchInput.value?.focus()
        }
      },
    },
  ],
  [
    { keys: 'Alt+M', label: 'Menu' },
    { keys: 'F4', label: 'Cari Struk' },
    { keys: '↑ / ↓', label: 'Pilih Baris' },
    { keys: 'PgUp/Dn', label: 'Halaman' },
    { keys: 'Enter', label: 'Cetak Ulang' },
    { keys: 'Del', label: 'Batalkan Transaksi' },
    { keys: 'Esc', label: 'Tutup' },
  ]
)

onMounted(async () => {
  searchInput.value?.focus()
  await fetchSales()
})

onUnmounted(() => {
  if (searchTimer) clearTimeout(searchTimer)
})
</script>

<template>
  <section class="space-y-4">
    <div>
      <h2 class="text-xl font-bold text-slate-900">Riwayat Transaksi</h2>
      <p class="text-xs text-slate-600">
        Cetak ulang struk 58mm atau batalkan transaksi (stok akan dikembalikan otomatis).
      </p>
    </div>

    <div class="flex flex-wrap items-center justify-between gap-3">
      <div class="w-full max-w-xs">
        <label for="cari-struk" class="sr-only">Cari nomor struk</label>
        <input
          id="cari-struk"
          ref="searchInput"
          v-model="searchQuery"
          type="text"
          placeholder="Cari nomor struk... (F4)"
          class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
        />
      </div>

      <div class="flex flex-wrap items-center gap-2 text-xs">
        <label for="riwayat-dari" class="font-medium text-slate-600">Dari:</label>
        <input
          id="riwayat-dari"
          v-model="dateFrom"
          type="date"
          class="rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
        />
        <label for="riwayat-sampai" class="font-medium text-slate-600">Sampai:</label>
        <input
          id="riwayat-sampai"
          v-model="dateTo"
          type="date"
          class="rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-sm text-slate-900"
        />
        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-2.5 py-1.5 font-medium text-slate-700 hover:bg-slate-100"
          @click="setTodayFilter"
        >
          Hari Ini
        </button>
        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-2.5 py-1.5 font-medium text-slate-700 hover:bg-slate-100"
          @click="clearDateFilter"
        >
          Semua Tanggal
        </button>
      </div>
    </div>

    <DataTable
      v-model:selected-index="selectedIndex"
      :columns="columns"
      :rows="sales"
      :loading="loading"
      empty-message="Belum ada transaksi penjualan pada filter ini."
      @row-activate="(row) => openReceiptModal(row)"
    >
      <template #cell-number="{ row }">
        <span class="font-mono text-xs font-semibold text-slate-900">{{ row.number }}</span>
      </template>

      <template #cell-created_at="{ row }">
        <span class="text-xs text-slate-600">{{ formatDateTime(row.created_at) }}</span>
      </template>

      <template #cell-payment_method_code="{ row }">
        <div class="text-xs font-medium text-slate-800">
          {{ paymentMethodLabel(row.payment_method_code) }}
        </div>
        <div v-if="row.payment_reference" class="font-mono text-[10px] text-slate-500">
          {{ row.payment_reference }}
        </div>
      </template>

      <template #cell-total="{ row }">
        <span class="font-semibold text-slate-900">{{ formatCurrency(row.total) }}</span>
      </template>

      <template #cell-paid="{ row }">
        {{ formatCurrency(row.paid) }}
      </template>

      <template #cell-change="{ row }">
        {{ formatCurrency(row.change) }}
      </template>

      <template #cell-status="{ row }">
        <span
          class="inline-flex rounded-full px-2 py-0.5 text-xs font-medium"
          :class="
            row.status === 'void' ? 'bg-red-100 text-red-800' : 'bg-emerald-100 text-emerald-800'
          "
        >
          {{ row.status === 'void' ? 'Batal' : 'Selesai' }}
        </span>
      </template>

      <template #actions="{ row }">
        <div class="inline-flex items-center gap-2">
          <button
            type="button"
            class="rounded border border-slate-300 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click.stop="openReceiptModal(row)"
          >
            Cetak Ulang
          </button>
          <button
            type="button"
            :disabled="row.status === 'void'"
            class="rounded border border-red-200 bg-red-50 px-2.5 py-1 text-xs font-medium text-red-700 hover:bg-red-100 disabled:cursor-not-allowed disabled:opacity-40"
            @click.stop="openVoidModal(row)"
          >
            Batalkan
          </button>
        </div>
      </template>
    </DataTable>

    <div class="flex flex-wrap items-center justify-between gap-3 text-sm text-slate-600">
      <div>
        Halaman <strong class="text-slate-900">{{ currentPage }}</strong> dari
        <strong class="text-slate-900">{{ totalPages }}</strong> (Total
        <strong class="text-slate-900">{{ totalCount }}</strong> transaksi)
      </div>

      <div class="flex items-center gap-2">
        <button
          type="button"
          :disabled="currentPage <= 1 || loading"
          class="rounded-md border border-slate-300 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100 disabled:cursor-not-allowed disabled:opacity-50"
          @click="goToPage(currentPage - 1)"
        >
          Sebelumnya (PgUp)
        </button>
        <button
          type="button"
          :disabled="currentPage >= totalPages || loading"
          class="rounded-md border border-slate-300 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100 disabled:cursor-not-allowed disabled:opacity-50"
          @click="goToPage(currentPage + 1)"
        >
          Berikutnya (PgDn)
        </button>
      </div>
    </div>

    <Receipt58mmModal v-model="receiptModalOpen" :receipt="activeReceipt" />

    <BaseModal v-model="voidModalOpen" title="Batalkan Transaksi">
      <form v-if="targetSale" class="space-y-4" @submit.prevent="confirmVoidSale">
        <div
          v-if="voidError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ voidError }}
        </div>

        <p class="text-sm text-slate-700">
          Batalkan transaksi <strong class="font-mono text-slate-900">{{ targetSale.number }}</strong>
          senilai <strong>{{ formatCurrency(targetSale.total) }}</strong>? Stok barang akan
          dikembalikan dan transaksi tetap tersimpan dengan status <strong>Batal</strong>.
        </p>

        <div v-if="!authStore.canVoidSale">
          <label for="riwayat-void-pin" class="block text-sm font-medium text-slate-700">
            PIN Admin <span class="text-red-600">*</span>
          </label>
          <input
            id="riwayat-void-pin"
            v-model="voidAdminPin"
            data-autofocus
            type="password"
            inputmode="numeric"
            autocomplete="off"
            placeholder="Masukkan PIN Admin"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-center text-base font-bold tracking-widest text-slate-900"
          />
        </div>

        <div>
          <label for="alasan-batal" class="block text-sm font-medium text-slate-700">
            Alasan Pembatalan (Opsional)
          </label>
          <input
            id="alasan-batal"
            v-model="voidReason"
            :data-autofocus="authStore.canVoidSale ? '' : undefined"
            type="text"
            placeholder="Contoh: Salah input barang"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="voidModalOpen = false"
          >
            Tutup (Esc)
          </button>
          <button
            type="submit"
            :disabled="voiding"
            class="rounded-md bg-red-600 px-4 py-2 text-sm font-semibold text-white hover:bg-red-700 disabled:opacity-60"
          >
            {{ voiding ? 'Membatalkan...' : 'Ya, Batalkan Transaksi (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>
  </section>
</template>

