<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import DataTable, { type TableColumn } from '@/components/DataTable.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { downloadCsvFile } from '@/utils/csv'
import { fetchAllPages } from '@/utils/supabasePagination'
import type { Product } from '@/types/product'

const PAGE_SIZE = 20

const columns: TableColumn[] = [
  { key: 'code', label: 'Kode', width: 'w-36' },
  { key: 'name', label: 'Nama Produk' },
  { key: 'stock', label: 'Stok', width: 'w-28', align: 'right' },
  { key: 'avg_cost', label: 'Biaya Rata-rata', width: 'w-36', align: 'right' },
  { key: 'inventory_value', label: 'Nilai Persediaan', width: 'w-40', align: 'right' },
]

const { showToast } = useToast()

const products = ref<Product[]>([])
const loading = ref(false)
const totalCount = ref(0)
const currentPage = ref(1)
const selectedIndex = ref(0)
const searchQuery = ref('')
const searchInput = ref<HTMLInputElement | null>(null)
let searchTimer: ReturnType<typeof setTimeout> | null = null

// Ringkasan & konsistensi
const consistency = ref<{
  total_products_value: number
  total_movements_cost: number
  diff: number
  is_consistent: boolean
} | null>(null)
const checkingConsistency = ref(false)

// Modal Inisialisasi Nilai Awal
const initModalOpen = ref(false)
const initializing = ref(false)

const totalPages = computed(() => Math.max(1, Math.ceil(totalCount.value / PAGE_SIZE)))

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(Number(value || 0))
}

async function fetchConsistency() {
  checkingConsistency.value = true
  try {
    const { data, error } = await supabase.rpc('check_inventory_consistency')
    if (error) {
      showToast('Gagal memeriksa konsistensi persediaan.', 'error')
      return
    }
    const res = data as {
      total_products_value: number
      total_movements_cost: number
      diff: number
      is_consistent: boolean
    }
    consistency.value = {
      total_products_value: Number(res.total_products_value ?? 0),
      total_movements_cost: Number(res.total_movements_cost ?? 0),
      diff: Number(res.diff ?? 0),
      is_consistent: Boolean(res.is_consistent),
    }
  } catch {
    showToast('Gagal terhubung ke server saat cek konsistensi.', 'error')
  } finally {
    checkingConsistency.value = false
  }
}

async function fetchProducts() {
  loading.value = true
  try {
    let query = supabase
      .from('products')
      .select(
        'id, code, name, category_id, unit, buy_price, sell_price, stock, min_stock, inventory_value, avg_cost, is_active, created_at',
        { count: 'exact' }
      )
      .eq('is_active', true)

    const kw = searchQuery.value.trim()
    if (kw) {
      query = query.or(`code.ilike.%${kw}%,name.ilike.%${kw}%`)
    }

    const from = (currentPage.value - 1) * PAGE_SIZE
    const to = from + PAGE_SIZE - 1

    const { data, count, error } = await query
      .order('name', { ascending: true })
      .range(from, to)

    if (error) {
      showToast('Gagal memuat nilai persediaan.', 'error')
      return
    }

    products.value = (data ?? []).map((p) => ({
      ...p,
      stock: Number(p.stock),
      buy_price: Number(p.buy_price),
      sell_price: Number(p.sell_price),
      inventory_value: Number(p.inventory_value ?? 0),
      avg_cost: Number(p.avg_cost ?? 0),
    }))
    totalCount.value = count ?? 0
    selectedIndex.value = products.value.length > 0 ? 0 : -1
  } catch {
    showToast('Gagal terhubung ke server saat memuat nilai persediaan.', 'error')
  } finally {
    loading.value = false
  }
}

async function confirmInitInventory() {
  if (initializing.value) return
  initializing.value = true
  try {
    const { data, error } = await supabase.rpc('init_inventory_values')
    if (error) {
      showToast(error.message || 'Gagal menginisialisasi nilai persediaan.', 'error')
      return
    }
    const res = data as { initialized_count?: number } | null
    showToast(
      `Inisialisasi selesai (${res?.initialized_count ?? 0} produk diperbarui).`,
      'success'
    )
    initModalOpen.value = false
    await Promise.all([fetchConsistency(), fetchProducts()])
  } catch {
    showToast('Gagal terhubung ke server.', 'error')
  } finally {
    initializing.value = false
  }
}

async function handleExportCsv() {
  try {
    const allRows = await fetchAllPages<
      Pick<Product, 'id' | 'code' | 'name' | 'unit' | 'stock' | 'avg_cost' | 'inventory_value'>
    >((from, to) =>
      supabase
        .from('products')
        .select('id, code, name, unit, stock, avg_cost, inventory_value')
        .eq('is_active', true)
        .order('name', { ascending: true })
        .range(from, to)
    )

    const csvRows: Array<Array<string | number>> = [
      ['Kode', 'Nama Produk', 'Satuan', 'Stok', 'Biaya Rata-rata', 'Nilai Persediaan'],
      ...allRows.map((p) => [
        p.code,
        p.name,
        p.unit,
        Number(p.stock),
        Number(p.avg_cost ?? 0),
        Number(p.inventory_value ?? 0),
      ]),
    ]
    const dateStamp = new Date().toISOString().slice(0, 10)
    downloadCsvFile(`nilai-persediaan-${dateStamp}.csv`, csvRows)
    showToast(`Nilai persediaan (${allRows.length} produk) berhasil diunduh.`, 'success')
  } catch {
    showToast('Gagal mengekspor nilai persediaan.', 'error')
  }
}

function goToPage(page: number) {
  if (page < 1 || page > totalPages.value || page === currentPage.value) return
  currentPage.value = page
  void fetchProducts()
}

watch(searchQuery, () => {
  if (searchTimer) clearTimeout(searchTimer)
  searchTimer = setTimeout(() => {
    currentPage.value = 1
    void fetchProducts()
  }, 250)
})

useKeyboardShortcuts(
  [
    {
      key: 'F4',
      label: 'Cari Produk',
      handler: () => {
        if (!initModalOpen.value) {
          searchInput.value?.focus()
          searchInput.value?.select()
        }
      },
    },
    {
      key: 'ArrowUp',
      label: 'Pilih Baris',
      handler: () => {
        if (!initModalOpen.value && selectedIndex.value > 0) selectedIndex.value--
      },
    },
    {
      key: 'ArrowDown',
      label: 'Pilih Baris',
      allowInInput: true,
      handler: () => {
        if (!initModalOpen.value && selectedIndex.value < products.value.length - 1) {
          selectedIndex.value++
        }
      },
    },
    {
      key: 'ArrowLeft',
      label: 'Halaman Sebelumnya',
      handler: () => {
        if (!initModalOpen.value) goToPage(currentPage.value - 1)
      },
    },
    {
      key: 'ArrowRight',
      label: 'Halaman Berikutnya',
      handler: () => {
        if (!initModalOpen.value) goToPage(currentPage.value + 1)
      },
    },
    {
      key: 'Escape',
      label: 'Tutup',
      allowInInput: true,
      handler: () => {
        if (initModalOpen.value) initModalOpen.value = false
      },
    },
  ],
  [
    {
      keys: 'F4',
      label: 'Cari Produk',
      action: () => {
        searchInput.value?.focus()
        searchInput.value?.select()
      },
    },
    { keys: '↑ / ↓', label: 'Pilih Baris' },
    { keys: '← / →', label: 'Halaman' },
    { keys: 'Esc', label: 'Tutup Modal' },
  ]
)

onMounted(async () => {
  searchInput.value?.focus()
  await Promise.all([fetchConsistency(), fetchProducts()])
})
</script>

<template>
  <div class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Nilai Persediaan</h2>
        <p class="text-xs text-slate-600">
          Nilai stok metode rata-rata bergerak (Moving Average) — satu sumber kebenaran dari pergerakan stok.
        </p>
      </div>

      <div class="flex flex-wrap items-center gap-2">
        <button
          type="button"
          class="rounded-md border border-amber-300 bg-amber-50 px-3.5 py-2 text-xs font-semibold text-amber-900 hover:bg-amber-100"
          @click="initModalOpen = true"
        >
          Inisialisasi Nilai Awal
        </button>
        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-3.5 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-100"
          @click="handleExportCsv"
        >
          Export CSV
        </button>
      </div>
    </div>

    <!-- Ringkasan & Cek Konsistensi -->
    <div class="grid grid-cols-1 gap-3 sm:grid-cols-3">
      <div class="rounded-lg border border-teal-200 bg-teal-50/70 p-4 shadow-sm">
        <p class="text-xs font-medium text-teal-800">Total Nilai Persediaan (Produk)</p>
        <p class="mt-1 text-xl font-bold tabular-nums text-teal-950">
          {{ consistency ? formatCurrency(consistency.total_products_value) : '...' }}
        </p>
      </div>

      <div class="rounded-lg border border-slate-200 bg-white p-4 shadow-sm">
        <p class="text-xs font-medium text-slate-500">Total Nilai Movement (stock_movements)</p>
        <p class="mt-1 text-xl font-bold tabular-nums text-slate-900">
          {{ consistency ? formatCurrency(consistency.total_movements_cost) : '...' }}
        </p>
      </div>

      <div
        class="flex items-center justify-between rounded-lg border p-4 shadow-sm"
        :class="
          consistency?.is_consistent
            ? 'border-emerald-200 bg-emerald-50 text-emerald-900'
            : 'border-red-200 bg-red-50 text-red-900'
        "
      >
        <div>
          <p class="text-xs font-medium">Cek Konsistensi</p>
          <p class="mt-1 text-sm font-bold">
            {{
              !consistency
                ? '...'
                : consistency.is_consistent
                  ? '✓ Sama (Konsisten)'
                  : `✕ Selisih ${formatCurrency(consistency.diff)}`
            }}
          </p>
        </div>
        <button
          type="button"
          :disabled="checkingConsistency"
          class="rounded border border-current bg-white/80 px-2.5 py-1 text-xs font-semibold hover:bg-white"
          @click="fetchConsistency"
        >
          {{ checkingConsistency ? '...' : 'Cek Ulang' }}
        </button>
      </div>
    </div>

    <div class="rounded-lg border border-slate-200 bg-white p-3.5 shadow-sm">
      <input
        ref="searchInput"
        v-model="searchQuery"
        type="text"
        placeholder="Cari kode atau nama produk... (F4)"
        class="w-full max-w-md rounded-md border border-slate-300 px-3 py-1.5 text-sm text-slate-900"
      />
    </div>

    <DataTable
      v-model:selected-index="selectedIndex"
      :columns="columns"
      :rows="products"
      :loading="loading"
      empty-message="Tidak ada produk."
    >
      <template #cell-code="{ row }">
        <span class="font-mono text-xs text-slate-700">{{ row.code }}</span>
      </template>

      <template #cell-name="{ row }">
        <span class="font-medium text-slate-900">{{ row.name }}</span>
      </template>

      <template #cell-stock="{ row }">
        <span class="tabular-nums">{{ row.stock }} {{ row.unit }}</span>
      </template>

      <template #cell-avg_cost="{ row }">
        <span class="tabular-nums text-slate-700">{{ formatCurrency(row.avg_cost ?? 0) }}</span>
      </template>

      <template #cell-inventory_value="{ row }">
        <span class="font-semibold tabular-nums text-slate-900">
          {{ formatCurrency(row.inventory_value ?? 0) }}
        </span>
      </template>
    </DataTable>

    <div
      class="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-slate-200 bg-white px-4 py-2.5 text-xs text-slate-600 shadow-sm"
    >
      <span>
        Menampilkan {{ products.length }} dari {{ totalCount }} produk · Halaman
        <strong>{{ currentPage }}</strong> / {{ totalPages }}
      </span>
      <div class="flex items-center gap-2">
        <button
          type="button"
          :disabled="currentPage <= 1"
          class="rounded border border-slate-300 bg-white px-3 py-1 font-medium text-slate-700 hover:bg-slate-100 disabled:opacity-50"
          @click="goToPage(currentPage - 1)"
        >
          ← Sebelumnya
        </button>
        <button
          type="button"
          :disabled="currentPage >= totalPages"
          class="rounded border border-slate-300 bg-white px-3 py-1 font-medium text-slate-700 hover:bg-slate-100 disabled:opacity-50"
          @click="goToPage(currentPage + 1)"
        >
          Berikutnya →
        </button>
      </div>
    </div>

    <BaseModal v-model="initModalOpen" title="Inisialisasi Nilai Persediaan Awal">
      <div class="space-y-4">
        <div class="rounded-md border border-amber-300 bg-amber-50 p-3 text-xs text-amber-900">
          <strong>Peringatan:</strong> Proses ini hanya dijalankan satu kali saat awal aktivasi penilaian stok. Untuk produk yang belum pernah diinisialisasi, sistem akan mengisi
          <code>inventory_value = stok × harga beli</code> dan mencatat movement penyeimbang bertipe <code>init</code>.
        </div>

        <div class="flex justify-end gap-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-1.5 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="initModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="button"
            :disabled="initializing"
            class="rounded-md bg-amber-600 px-4 py-1.5 text-sm font-semibold text-white hover:bg-amber-700 disabled:opacity-50"
            @click="confirmInitInventory"
          >
            {{ initializing ? 'Memproses...' : 'Ya, Jalankan Inisialisasi' }}
          </button>
        </div>
      </div>
    </BaseModal>
  </div>
</template>
