<script setup lang="ts">
import { onMounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import DataList from '@/components/DataList.vue'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import type { Product } from '@/types/product'

interface StockMovementRow {
  id: string
  product_id: string
  type: string
  qty: number
  ref_id: string | null
  note: string
  created_at: string
}

const PAGE_SIZE = 20

const { showToast } = useToast()

const rows = ref<Product[]>([])
const loading = ref(false)
const loadingMore = ref(false)
const hasMore = ref(false)
const page = ref(1)
const searchQuery = ref('')
let searchTimer: ReturnType<typeof setTimeout> | null = null

const detailOpen = ref(false)
const selectedProduct = ref<Product | null>(null)
const movements = ref<StockMovementRow[]>([])
const loadingMovements = ref(false)

function formatRupiah(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(Number(value || 0))
}

async function fetchProducts(append = false) {
  if (append) loadingMore.value = true
  else loading.value = true

  try {
    const from = (page.value - 1) * PAGE_SIZE
    const to = from + PAGE_SIZE - 1

    let query = supabase
      .from('products')
      .select(
        'id, code, name, category_id, unit, buy_price, sell_price, stock, min_stock, is_active, created_at, categories(id, name)',
        { count: 'exact' }
      )
      .order('name', { ascending: true })
      .range(from, to)

    const kw = searchQuery.value.trim().replace(/[(),]/g, ' ')
    if (kw) {
      query = query.or(`name.ilike.%${kw}%,code.ilike.%${kw}%`)
    }

    const { data, count, error } = await query
    if (error) {
      showToast('Gagal memuat daftar produk.', 'error')
      return
    }

    const mapped: Product[] = (data ?? []).map((row) => ({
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
      categories: Array.isArray(row.categories) ? row.categories[0] ?? null : row.categories,
    }))

    rows.value = append ? [...rows.value, ...mapped] : mapped
    hasMore.value = rows.value.length < Number(count ?? 0)
  } finally {
    loading.value = false
    loadingMore.value = false
  }
}

function loadMore() {
  if (loadingMore.value || !hasMore.value) return
  page.value += 1
  void fetchProducts(true)
}

async function openDetail(product: Product) {
  selectedProduct.value = product
  detailOpen.value = true
  loadingMovements.value = true
  movements.value = []
  try {
    const { data, error } = await supabase
      .from('stock_movements')
      .select('id, product_id, type, qty, ref_id, note, created_at')
      .eq('product_id', product.id)
      .order('created_at', { ascending: false })
      .limit(10)

    if (error) {
      showToast('Gagal memuat kartu stok ringkas.', 'error')
      return
    }
    movements.value = (data ?? []) as StockMovementRow[]
  } finally {
    loadingMovements.value = false
  }
}

watch(searchQuery, () => {
  if (searchTimer) clearTimeout(searchTimer)
  searchTimer = setTimeout(() => {
    page.value = 1
    void fetchProducts(false)
  }, 250)
})

onMounted(() => fetchProducts(false))
</script>

<template>
  <div class="space-y-3">
    <input
      v-model="searchQuery"
      type="search"
      autocomplete="off"
      placeholder="Cari nama atau kode produk..."
      class="min-h-[44px] w-full rounded-xl border border-slate-300 bg-white px-3.5 py-2 text-base text-slate-900 shadow-sm"
    />

    <DataList
      :rows="rows"
      :loading="loading"
      :loading-more="loadingMore"
      :has-more="hasMore"
      empty-message="Produk tidak ditemukan."
      @row-click="openDetail"
      @load-more="loadMore"
    >
      <template #title="{ row }">
        <div class="text-sm font-bold text-slate-900">{{ row.name }}</div>
        <div class="font-mono text-[11px] text-slate-500">{{ row.code }}</div>
      </template>

      <template #status="{ row }">
        <span
          class="inline-flex rounded-full px-2.5 py-0.5 text-[11px] font-semibold"
          :class="
            row.stock <= row.min_stock
              ? 'bg-red-100 text-red-700'
              : 'bg-emerald-100 text-emerald-800'
          "
        >
          Stok: {{ row.stock }} {{ row.unit }}
        </span>
      </template>

      <template #info="{ row }">
        <div class="flex items-center justify-between">
          <span>Kategori: {{ row.categories?.name || '-' }}</span>
          <span class="font-bold text-slate-900">{{ formatRupiah(row.sell_price) }}</span>
        </div>
      </template>
    </DataList>

    <BaseModal v-model="detailOpen" :title="selectedProduct?.name || 'Detail Produk'">
      <div v-if="selectedProduct" class="space-y-4 text-sm">
        <div class="grid grid-cols-2 gap-3 rounded-xl bg-slate-50 p-3 text-xs">
          <div>
            <div class="text-slate-500">Kode / Barcode</div>
            <div class="font-mono font-semibold text-slate-900">{{ selectedProduct.code }}</div>
          </div>
          <div>
            <div class="text-slate-500">Kategori</div>
            <div class="font-semibold text-slate-900">{{ selectedProduct.categories?.name || '-' }}</div>
          </div>
          <div>
            <div class="text-slate-500">Harga Beli</div>
            <div class="font-semibold text-slate-900">{{ formatRupiah(selectedProduct.buy_price) }}</div>
          </div>
          <div>
            <div class="text-slate-500">Harga Jual</div>
            <div class="font-bold text-teal-700">{{ formatRupiah(selectedProduct.sell_price) }}</div>
          </div>
          <div>
            <div class="text-slate-500">Stok Saat Ini</div>
            <div class="font-bold text-slate-900">{{ selectedProduct.stock }} {{ selectedProduct.unit }}</div>
          </div>
          <div>
            <div class="text-slate-500">Stok Minimum</div>
            <div class="font-semibold text-slate-900">{{ selectedProduct.min_stock }} {{ selectedProduct.unit }}</div>
          </div>
        </div>

        <div>
          <h4 class="mb-2 text-xs font-bold uppercase tracking-wide text-slate-600">
            Kartu Stok Ringkas (10 Terakhir)
          </h4>
          <div v-if="loadingMovements" class="text-xs text-slate-500">Memuat riwayat stok...</div>
          <div v-else-if="movements.length === 0" class="text-xs text-slate-400">
            Belum ada pergerakan stok.
          </div>
          <div v-else class="divide-y divide-slate-100 rounded-xl border border-slate-200">
            <div
              v-for="m in movements"
              :key="m.id"
              class="flex items-center justify-between px-3 py-2 text-xs"
            >
              <div>
                <div class="font-semibold text-slate-800">{{ m.type }}</div>
                <div class="text-[11px] text-slate-500">{{ m.note || '-' }} · {{ m.created_at.slice(0, 10) }}</div>
              </div>
              <div
                class="font-mono font-bold"
                :class="Number(m.qty) >= 0 ? 'text-emerald-700' : 'text-red-700'"
              >
                {{ Number(m.qty) > 0 ? `+${m.qty}` : m.qty }}
              </div>
            </div>
          </div>
        </div>
      </div>
    </BaseModal>
  </div>
</template>

