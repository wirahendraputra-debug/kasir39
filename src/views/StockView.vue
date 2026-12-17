<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import DataTable, { type TableColumn } from '@/components/DataTable.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { fetchAllPages } from '@/utils/supabasePagination'
import type { StockMovement } from '@/types/logistics'
import type { Product } from '@/types/product'

const columns: TableColumn[] = [
  { key: 'code', label: 'Kode / Barcode', width: 'w-36' },
  { key: 'name', label: 'Nama Produk' },
  { key: 'unit', label: 'Satuan', width: 'w-24', align: 'center' },
  { key: 'stock', label: 'Stok Saat Ini', width: 'w-28', align: 'right' },
  { key: 'min_stock', label: 'Stok Min', width: 'w-28', align: 'right' },
  { key: 'status', label: 'Status Stok', width: 'w-28', align: 'center' },
]

const PAGE_SIZE = 15

const products = ref<Product[]>([])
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
const onlyLowStock = ref(false)
const selectedIndex = ref(0)
const searchInput = ref<HTMLInputElement | null>(null)

// Modal penyesuaian / stok awal
const adjustModalOpen = ref(false)
const adjustingProduct = ref<Product | null>(null)
const formNewStock = ref(0)
const formUnitCost = ref(0)
const formAdjustmentKind = ref<'selisih' | 'rusak_kedaluwarsa'>('selisih')
const formNote = ref('')
const formError = ref('')
const savingAdjust = ref(false)
const noteInput = ref<HTMLInputElement | null>(null)

// Modal kartu stok
const cardModalOpen = ref(false)
const cardProduct = ref<Product | null>(null)
const movements = ref<StockMovement[]>([])
const loadingMovements = ref(false)
const movementsError = ref('')

const isAnyModalOpen = computed(() => adjustModalOpen.value || cardModalOpen.value)

const lowStockCount = computed(
  () => products.value.filter((p) => p.stock <= p.min_stock).length
)

const filteredProducts = computed(() => {
  const keyword = searchQuery.value.trim().toLowerCase()
  return products.value.filter((item) => {
    if (onlyLowStock.value && item.stock > item.min_stock) return false
    if (!keyword) return true
    return (
      item.name.toLowerCase().includes(keyword) || item.code.toLowerCase().includes(keyword)
    )
  })
})

const totalPages = computed(() => Math.max(1, Math.ceil(filteredProducts.value.length / PAGE_SIZE)))

const paginatedProducts = computed(() => {
  const from = (currentPage.value - 1) * PAGE_SIZE
  return filteredProducts.value.slice(from, from + PAGE_SIZE)
})

const selectedProduct = computed<Product | null>(() => {
  if (selectedIndex.value < 0 || selectedIndex.value >= paginatedProducts.value.length) {
    return null
  }
  return paginatedProducts.value[selectedIndex.value]
})

const stockDiff = computed(() => {
  if (!adjustingProduct.value) return 0
  return Number((Number(formNewStock.value || 0) - adjustingProduct.value.stock).toFixed(2))
})

const totalMovementQty = computed(() =>
  Number(movements.value.reduce((sum, m) => sum + Number(m.qty), 0).toFixed(2))
)

watch([searchQuery, onlyLowStock], () => {
  currentPage.value = 1
  selectedIndex.value = paginatedProducts.value.length > 0 ? 0 : -1
})

watch(paginatedProducts, (list) => {
  if (list.length === 0) {
    selectedIndex.value = -1
  } else if (selectedIndex.value < 0 || selectedIndex.value >= list.length) {
    selectedIndex.value = 0
  }
})

function goToPage(page: number) {
  if (page < 1 || page > totalPages.value || page === currentPage.value) return
  currentPage.value = page
  selectedIndex.value = 0
}

async function fetchProducts() {
  loading.value = true
  pageError.value = ''
  try {
    const data = await fetchAllPages<Record<string, unknown>>((from, to) =>
      supabase
        .from('products')
        .select(
          'id, code, name, category_id, unit, buy_price, sell_price, stock, min_stock, is_active, created_at'
        )
        .eq('is_active', true)
        .order('name', { ascending: true })
        .range(from, to)
    )

    products.value = data.map((row) => ({
      id: String(row.id),
      code: String(row.code),
      name: String(row.name),
      category_id: row.category_id ? String(row.category_id) : null,
      unit: String(row.unit),
      buy_price: Number(row.buy_price),
      sell_price: Number(row.sell_price),
      stock: Number(row.stock),
      min_stock: Number(row.min_stock),
      is_active: Boolean(row.is_active),
      created_at: String(row.created_at),
    }))
  } catch {
    pageError.value = 'Gagal memuat data stok produk. Periksa koneksi internet Anda.'
  } finally {
    loading.value = false
  }
}

function moveSelection(delta: number) {
  const count = paginatedProducts.value.length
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

function openAdjustModal(product: Product) {
  adjustingProduct.value = product
  formNewStock.value = product.stock
  formUnitCost.value = Number(product.avg_cost || product.buy_price || 0)
  formAdjustmentKind.value = 'selisih'
  formNote.value = product.stock === 0 ? 'Stok awal' : ''
  formError.value = ''
  adjustModalOpen.value = true
}

async function saveAdjustment() {
  if (!adjustingProduct.value || savingAdjust.value) return

  const newStock = Number(formNewStock.value)
  const cleanNote = formNote.value.trim()

  if (Number.isNaN(newStock) || newStock < 0) {
    formError.value = 'Stok baru tidak boleh negatif.'
    return
  }
  if (!cleanNote) {
    formError.value = 'Alasan penyesuaian stok wajib diisi.'
    noteInput.value?.focus()
    return
  }

  if (stockDiff.value > 0 && (Number.isNaN(Number(formUnitCost.value)) || Number(formUnitCost.value) < 0)) {
    formError.value = 'Harga modal per satuan tidak boleh negatif.'
    return
  }

  savingAdjust.value = true
  formError.value = ''
  try {
    const { error } = await supabase.rpc('adjust_stock', {
      p_product_id: adjustingProduct.value.id,
      p_new_stock: newStock,
      p_note: cleanNote,
      p_unit_cost: stockDiff.value > 0 ? Number(formUnitCost.value) : null,
      p_adjustment_kind: formAdjustmentKind.value,
    })

    if (error) {
      formError.value = error.message || 'Gagal menyimpan penyesuaian stok.'
      return
    }

    adjustModalOpen.value = false
    await fetchProducts()
  } catch {
    formError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    savingAdjust.value = false
  }
}

async function openStockCard(product: Product) {
  cardProduct.value = product
  movements.value = []
  movementsError.value = ''
  cardModalOpen.value = true
  loadingMovements.value = true

  try {
    const { data, error } = await supabase
      .from('stock_movements')
      .select('id, product_id, type, qty, ref_id, note, unit_cost, total_cost, created_at')
      .eq('product_id', product.id)
      .order('created_at', { ascending: false })
      .limit(100)

    if (error) {
      movementsError.value = 'Gagal memuat kartu stok.'
      return
    }

    movements.value = (data ?? []).map((row) => ({
      ...row,
      qty: Number(row.qty),
      unit_cost: Number(row.unit_cost ?? 0),
      total_cost: Number(row.total_cost ?? 0),
    }))
  } catch {
    movementsError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    loadingMovements.value = false
  }
}

function formatMovementType(type: StockMovement['type']): string {
  if (type === 'purchase') return 'Barang Masuk'
  if (type === 'sale') return 'Penjualan'
  if (type === 'void_sale') return 'Batal Jual'
  if (type === 'init') return 'Inisialisasi'
  return 'Penyesuaian'
}

function formatRupiah(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(Number(value || 0))
}

function formatDateTime(iso: string): string {
  return new Date(iso).toLocaleString('id-ID', {
    dateStyle: 'short',
    timeStyle: 'short',
  })
}

useKeyboardShortcuts(
  [
    {
      key: 'F2',
      label: 'Sesuaikan Stok',
      handler: () => {
        if (!isAnyModalOpen.value && selectedProduct.value) {
          openAdjustModal(selectedProduct.value)
        }
      },
    },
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
      label: 'Sesuaikan Stok',
      allowInInput: true,
      handler: () => {
        if (!isAnyModalOpen.value && selectedProduct.value) {
          openAdjustModal(selectedProduct.value)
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
    { keys: 'F4', label: 'Cari' },
    { keys: '↑ / ↓', label: 'Pilih Baris' },
    { keys: 'PgUp/Dn', label: 'Halaman' },
    { keys: 'F2 / Enter', label: 'Sesuaikan Stok' },
    { keys: 'Esc', label: 'Batal / Tutup' },
  ]
)

onMounted(async () => {
  searchInput.value?.focus()
  await fetchProducts()
})
</script>

<template>
  <section class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Stok &amp; Kartu Stok</h2>
        <p class="text-xs text-slate-600">
          Atur stok awal, penyesuaian stok (opname/rusak), pantau stok menipis, dan lihat kartu
          stok per produk.
        </p>
      </div>

      <div class="flex items-center gap-2">
        <button
          type="button"
          :disabled="!selectedProduct"
          class="rounded-md border border-slate-300 bg-white px-3 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100 disabled:opacity-50"
          @click="selectedProduct && openStockCard(selectedProduct)"
        >
          Kartu Stok
        </button>
        <button
          type="button"
          :disabled="!selectedProduct"
          class="rounded-md bg-teal-600 px-4 py-2 text-sm font-semibold text-white hover:bg-teal-700 disabled:opacity-50"
          @click="selectedProduct && openAdjustModal(selectedProduct)"
        >
          Sesuaikan Stok (F2)
        </button>
      </div>
    </div>

    <div class="flex flex-wrap items-center justify-between gap-3">
      <div class="w-full max-w-sm">
        <label for="cari-stok" class="sr-only">Cari nama atau barcode produk</label>
        <input
          id="cari-stok"
          ref="searchInput"
          v-model="searchQuery"
          type="text"
          placeholder="Cari nama atau scan barcode... (F4)"
          class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
        />
      </div>

      <div class="flex items-center gap-2">
        <button
          type="button"
          class="rounded-md border px-3 py-1.5 text-xs font-semibold"
          :class="
            !onlyLowStock
              ? 'border-teal-600 bg-teal-50 text-teal-700'
              : 'border-slate-300 bg-white text-slate-700 hover:bg-slate-100'
          "
          @click="onlyLowStock = false"
        >
          Semua Produk ({{ products.length }})
        </button>
        <button
          type="button"
          class="rounded-md border px-3 py-1.5 text-xs font-semibold"
          :class="
            onlyLowStock
              ? 'border-red-600 bg-red-50 text-red-700'
              : 'border-slate-300 bg-white text-slate-700 hover:bg-slate-100'
          "
          @click="onlyLowStock = true"
        >
          Stok Menipis ({{ lowStockCount }})
        </button>
      </div>
    </div>

    <DataTable
      v-model:selected-index="selectedIndex"
      :columns="columns"
      :rows="paginatedProducts"
      :loading="loading"
      empty-message="Tidak ada produk yang cocok."
      @row-activate="(row) => openAdjustModal(row)"
    >
      <template #cell-code="{ row }">
        <span class="font-mono text-xs text-slate-700">{{ row.code }}</span>
      </template>

      <template #cell-stock="{ row }">
        <span
          class="font-semibold"
          :class="row.stock <= row.min_stock ? 'text-red-600' : 'text-slate-900'"
        >
          {{ row.stock }}
        </span>
      </template>

      <template #cell-status="{ row }">
        <span
          class="inline-flex rounded-full px-2 py-0.5 text-xs font-medium"
          :class="
            row.stock <= row.min_stock
              ? 'bg-red-100 text-red-800'
              : 'bg-emerald-100 text-emerald-800'
          "
        >
          {{ row.stock <= row.min_stock ? 'Menipis' : 'Aman' }}
        </span>
      </template>

      <template #actions="{ row }">
        <div class="inline-flex items-center gap-2">
          <button
            type="button"
            class="rounded border border-slate-300 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click.stop="openAdjustModal(row)"
          >
            Sesuaikan
          </button>
          <button
            type="button"
            class="rounded border border-teal-200 bg-teal-50 px-2.5 py-1 text-xs font-medium text-teal-700 hover:bg-teal-100"
            @click.stop="openStockCard(row)"
          >
            Kartu Stok
          </button>
        </div>
      </template>
    </DataTable>

    <div class="flex flex-wrap items-center justify-between gap-3 text-sm text-slate-600">
      <div>
        Halaman <strong class="text-slate-900">{{ currentPage }}</strong> dari
        <strong class="text-slate-900">{{ totalPages }}</strong> (Total
        <strong class="text-slate-900">{{ filteredProducts.length }}</strong> produk)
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

    <BaseModal v-model="adjustModalOpen" title="Stok Awal / Penyesuaian Stok">
      <form v-if="adjustingProduct" class="space-y-4" @submit.prevent="saveAdjustment">
        <div
          v-if="formError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ formError }}
        </div>

        <div class="rounded-md bg-slate-100 p-3 text-xs text-slate-700">
          <div class="font-semibold text-slate-900">{{ adjustingProduct.name }}</div>
          <div class="mt-0.5">
            Stok sistem saat ini:
            <strong class="text-slate-900">
              {{ adjustingProduct.stock }} {{ adjustingProduct.unit }}
            </strong>
          </div>
        </div>

        <div>
          <label for="stok-baru" class="block text-sm font-medium text-slate-700">
            Stok Fisik Baru ({{ adjustingProduct.unit }})
          </label>
          <input
            id="stok-baru"
            v-model.number="formNewStock"
            data-autofocus
            type="number"
            min="0"
            step="any"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="noteInput?.focus()"
          />
          <p class="mt-1 text-xs text-slate-600">
            Selisih movement:
            <strong
              :class="
                stockDiff > 0
                  ? 'text-emerald-700'
                  : stockDiff < 0
                    ? 'text-red-700'
                    : 'text-slate-700'
              "
            >
              {{ stockDiff > 0 ? `+${stockDiff}` : stockDiff }}
            </strong>
          </p>
        </div>

        <div v-if="stockDiff > 0">
          <label for="stok-harga-modal" class="block text-sm font-medium text-slate-700">
            Harga Modal / {{ adjustingProduct.unit }} (Rp) <span class="text-red-600">*</span>
          </label>
          <input
            id="stok-harga-modal"
            v-model.number="formUnitCost"
            type="number"
            min="0"
            step="1"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-right text-sm text-slate-900"
          />
          <div class="mt-1 text-right text-[11px] font-semibold text-teal-700">
            {{ formatRupiah(Number(formUnitCost) || 0) }}
          </div>
        </div>

        <div v-if="stockDiff < 0">
          <label for="stok-jenis-penyesuaian" class="block text-sm font-medium text-slate-700">
            Jenis Penyesuaian
          </label>
          <select
            id="stok-jenis-penyesuaian"
            v-model="formAdjustmentKind"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="noteInput?.focus()"
          >
            <option value="selisih">Selisih Persediaan (Opname)</option>
            <option value="rusak_kedaluwarsa">Barang Rusak / Kedaluwarsa</option>
          </select>
        </div>

        <div>
          <label for="stok-alasan" class="block text-sm font-medium text-slate-700">
            Alasan Penyesuaian <span class="text-red-600">*</span>
          </label>
          <input
            id="stok-alasan"
            ref="noteInput"
            v-model="formNote"
            type="text"
            placeholder="Contoh: Stok awal, Hitung fisik / opname, Barang rusak"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
          <div class="mt-1.5 flex flex-wrap gap-1.5">
            <button
              type="button"
              class="rounded border border-slate-300 bg-slate-50 px-2 py-0.5 text-[11px] text-slate-700 hover:bg-slate-100"
              @click="formNote = 'Stok awal'"
            >
              Stok awal
            </button>
            <button
              type="button"
              class="rounded border border-slate-300 bg-slate-50 px-2 py-0.5 text-[11px] text-slate-700 hover:bg-slate-100"
              @click="formNote = 'Hitung fisik / opname'"
            >
              Hitung fisik / opname
            </button>
            <button
              type="button"
              class="rounded border border-slate-300 bg-slate-50 px-2 py-0.5 text-[11px] text-slate-700 hover:bg-slate-100"
              @click="formNote = 'Barang rusak / kedaluwarsa'"
            >
              Barang rusak
            </button>
          </div>
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="adjustModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="savingAdjust"
            class="rounded-md bg-teal-600 px-4 py-2 text-sm font-semibold text-white hover:bg-teal-700 disabled:opacity-60"
          >
            {{ savingAdjust ? 'Menyimpan...' : 'Simpan (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>

    <BaseModal v-model="cardModalOpen" title="Kartu Stok Produk" max-width="max-w-3xl">
      <div v-if="cardProduct" class="space-y-3">
        <div class="flex flex-wrap items-center justify-between gap-2 rounded bg-slate-100 p-3 text-xs">
          <div>
            <span class="font-mono text-slate-600">{{ cardProduct.code }}</span>
            <strong class="ml-2 text-sm text-slate-900">{{ cardProduct.name }}</strong>
          </div>
          <div class="text-slate-700">
            Stok saat ini:
            <strong class="text-slate-900">{{ cardProduct.stock }} {{ cardProduct.unit }}</strong>
            · Total movement:
            <strong class="text-slate-900">{{ totalMovementQty }}</strong>
          </div>
        </div>

        <div
          v-if="movementsError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ movementsError }}
        </div>

        <div class="max-h-80 overflow-auto rounded border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-100 font-semibold text-slate-700">
              <tr>
                <th class="px-3 py-2 text-left">Waktu</th>
                <th class="px-3 py-2 text-left">Jenis</th>
                <th class="px-3 py-2 text-right">Perubahan</th>
                <th class="px-3 py-2 text-right">Biaya/Satuan</th>
                <th class="px-3 py-2 text-right">Total Nilai</th>
                <th class="px-3 py-2 text-left">Keterangan</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-200 bg-white">
              <tr v-if="loadingMovements">
                <td colspan="6" class="px-3 py-6 text-center text-slate-500">
                  Memuat riwayat stok...
                </td>
              </tr>
              <tr v-else-if="movements.length === 0">
                <td colspan="6" class="px-3 py-6 text-center text-slate-500">
                  Belum ada riwayat pergerakan stok.
                </td>
              </tr>
              <tr v-for="m in movements" v-else :key="m.id">
                <td class="px-3 py-2 text-slate-600">{{ formatDateTime(m.created_at) }}</td>
                <td class="px-3 py-2 font-medium text-slate-800">
                  {{ formatMovementType(m.type) }}
                </td>
                <td
                  class="px-3 py-2 text-right font-mono font-semibold"
                  :class="m.qty > 0 ? 'text-emerald-700' : 'text-red-700'"
                >
                  {{ m.qty > 0 ? `+${m.qty}` : m.qty }}
                </td>
                <td class="px-3 py-2 text-right tabular-nums text-slate-700">
                  {{ formatRupiah(m.unit_cost ?? 0) }}
                </td>
                <td
                  class="px-3 py-2 text-right font-semibold tabular-nums"
                  :class="(m.total_cost ?? 0) >= 0 ? 'text-emerald-700' : 'text-red-700'"
                >
                  {{ formatRupiah(m.total_cost ?? 0) }}
                </td>
                <td class="px-3 py-2 text-slate-700">{{ m.note || '-' }}</td>
              </tr>
            </tbody>
          </table>
        </div>

        <div class="flex justify-end pt-1">
          <button
            type="button"
            data-autofocus
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="cardModalOpen = false"
          >
            Tutup (Esc)
          </button>
        </div>
      </div>
    </BaseModal>
  </section>
</template>

