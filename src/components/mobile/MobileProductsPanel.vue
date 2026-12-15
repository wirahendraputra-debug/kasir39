<script setup lang="ts">
import { onMounted, ref, watch } from 'vue'
import BarcodeScanner from '@/components/BarcodeScanner.vue'
import BaseModal from '@/components/BaseModal.vue'
import DataList from '@/components/DataList.vue'
import { useOnlineStatus } from '@/composables/useOnlineStatus'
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

type MobileProduct = Product & { avg_cost?: number }

const PAGE_SIZE = 20

const { isOnline } = useOnlineStatus()
const { showToast } = useToast()

const rows = ref<MobileProduct[]>([])
const loading = ref(false)
const loadingMore = ref(false)
const hasMore = ref(false)
const page = ref(1)
const searchQuery = ref('')
let searchTimer: ReturnType<typeof setTimeout> | null = null

const scannerOpen = ref(false)
const detailOpen = ref(false)
const selectedProduct = ref<MobileProduct | null>(null)
const movements = ref<StockMovementRow[]>([])
const loadingMovements = ref(false)

// Penyesuaian stok sederhana
const showAdjustForm = ref(false)
const adjustPhysicalQty = ref<number>(0)
const adjustKind = ref<'selisih' | 'rusak_kedaluwarsa'>('selisih')
const adjustReason = ref('')
const savingAdjust = ref(false)

function formatRupiah(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(Number(value || 0))
}

function mapProductRow(row: Record<string, unknown>): MobileProduct {
  const rawCats = row.categories
  const cat = Array.isArray(rawCats) ? (rawCats[0] ?? null) : (rawCats ?? null)
  return {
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
    avg_cost: row.avg_cost !== undefined && row.avg_cost !== null ? Number(row.avg_cost) : undefined,
    categories: cat as MobileProduct['categories'],
  }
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
        'id, code, name, category_id, unit, buy_price, avg_cost, sell_price, stock, min_stock, is_active, created_at, categories(id, name)',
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

    const mapped = (data ?? []).map((r) => mapProductRow(r as Record<string, unknown>))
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

async function loadMovements(productId: string) {
  loadingMovements.value = true
  movements.value = []
  try {
    const { data, error } = await supabase
      .from('stock_movements')
      .select('id, product_id, type, qty, ref_id, note, created_at')
      .eq('product_id', productId)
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

async function openDetail(product: MobileProduct) {
  selectedProduct.value = product
  showAdjustForm.value = false
  adjustPhysicalQty.value = product.stock
  adjustKind.value = 'selisih'
  adjustReason.value = ''
  detailOpen.value = true
  await loadMovements(product.id)
}

async function onBarcodeDetected(code: string) {
  const clean = code.trim()
  if (!clean) return

  const { data, error } = await supabase
    .from('products')
    .select(
      'id, code, name, category_id, unit, buy_price, avg_cost, sell_price, stock, min_stock, is_active, created_at, categories(id, name)'
    )
    .eq('code', clean)
    .maybeSingle()

  if (error) {
    showToast('Gagal memeriksa kode barang.', 'error')
    return
  }

  if (!data) {
    showToast('Barang belum terdaftar', 'error')
    return
  }

  await openDetail(mapProductRow(data as Record<string, unknown>))
}

async function submitStockAdjustment() {
  if (!selectedProduct.value || savingAdjust.value) return
  if (!isOnline.value) {
    showToast('Penyesuaian stok hanya tersedia saat online.', 'error')
    return
  }

  const newStock = Number(adjustPhysicalQty.value)
  if (Number.isNaN(newStock) || newStock < 0) {
    showToast('Jumlah fisik tidak boleh negatif.', 'error')
    return
  }
  if (!adjustReason.value.trim()) {
    showToast('Alasan penyesuaian stok wajib diisi.', 'error')
    return
  }

  savingAdjust.value = true
  try {
    const { data, error } = await supabase.rpc('adjust_stock', {
      p_product_id: selectedProduct.value.id,
      p_new_stock: newStock,
      p_note: adjustReason.value.trim(),
      p_unit_cost: null,
      p_adjustment_kind: adjustKind.value,
    })

    if (error) {
      showToast(error.message || 'Gagal menyimpan penyesuaian stok.', 'error')
      return
    }

    const res = data as { changed?: boolean; stock?: number } | null
    if (res?.changed) {
      selectedProduct.value = {
        ...selectedProduct.value,
        stock: Number(res.stock ?? newStock),
      }
      showToast('Penyesuaian stok berhasil disimpan.', 'success')
    } else {
      showToast('Stok fisik sama dengan stok sistem.', 'success')
    }

    showAdjustForm.value = false
    page.value = 1
    await Promise.all([fetchProducts(false), loadMovements(selectedProduct.value.id)])
  } finally {
    savingAdjust.value = false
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
    <!-- Cari & Scan -->
    <div class="flex gap-2">
      <input
        v-model="searchQuery"
        type="search"
        autocomplete="off"
        placeholder="Cari nama atau kode..."
        class="min-h-[44px] min-w-0 flex-1 rounded-xl border border-slate-300 bg-white px-3.5 py-2 text-base text-slate-900 shadow-sm"
      />
      <button
        type="button"
        class="inline-flex min-h-[44px] shrink-0 items-center gap-1.5 rounded-xl bg-teal-700 px-3.5 text-sm font-semibold text-white shadow-sm active:bg-teal-800"
        @click="scannerOpen = true"
      >
        <svg class="h-4 w-4" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2">
          <path stroke-linecap="round" stroke-linejoin="round" d="M3 7V5a2 2 0 012-2h2M17 3h2a2 2 0 012 2v2M21 17v2a2 2 0 01-2 2h-2M7 21H5a2 2 0 01-2-2v-2M7 12h10" />
        </svg>
        <span>Scan</span>
      </button>
    </div>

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

    <!-- Pemindai Barcode Kamera -->
    <BarcodeScanner
      v-model="scannerOpen"
      title="Scan Cek Stok"
      @detected="onBarcodeDetected"
    />

    <!-- Detail Produk & Penyesuaian Stok -->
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
          <div v-if="selectedProduct.avg_cost && selectedProduct.avg_cost > 0">
            <div class="text-slate-500">Biaya Rata-rata</div>
            <div class="font-semibold text-slate-900">{{ formatRupiah(selectedProduct.avg_cost) }}</div>
          </div>
          <div>
            <div class="text-slate-500">Stok Saat Ini</div>
            <div class="font-bold text-slate-900">{{ selectedProduct.stock }} {{ selectedProduct.unit }}</div>
          </div>
        </div>

        <!-- Penyesuaian Stok Sederhana -->
        <div class="rounded-xl border border-slate-200 p-3 space-y-3">
          <div class="flex items-center justify-between">
            <span class="text-xs font-bold uppercase tracking-wide text-slate-700">
              Penyesuaian Stok
            </span>
            <button
              type="button"
              class="min-h-[44px] rounded-xl border border-teal-700 px-3 text-xs font-semibold text-teal-700 active:bg-teal-50"
              @click="showAdjustForm = !showAdjustForm"
            >
              {{ showAdjustForm ? 'Tutup Form' : 'Sesuaikan Stok' }}
            </button>
          </div>

          <form v-if="showAdjustForm" class="space-y-3 border-t border-slate-100 pt-3" @submit.prevent="submitStockAdjustment">
            <div
              v-if="!isOnline"
              class="rounded-xl border border-red-200 bg-red-50 p-2.5 text-xs text-red-700"
            >
              Sedang offline. Penyesuaian stok hanya tersedia saat online.
            </div>

            <div>
              <label class="mb-1 block text-xs font-semibold text-slate-700">
                Jumlah Fisik ({{ selectedProduct.unit }})
              </label>
              <input
                v-model.number="adjustPhysicalQty"
                type="number"
                inputmode="decimal"
                autocomplete="off"
                min="0"
                step="any"
                class="min-h-[44px] w-full rounded-xl border border-slate-300 px-3 text-base text-slate-900"
              />
            </div>

            <div>
              <label class="mb-1 block text-xs font-semibold text-slate-700">
                Jenis Penyesuaian
              </label>
              <select
                v-model="adjustKind"
                class="min-h-[44px] w-full rounded-xl border border-slate-300 bg-white px-3 text-base text-slate-900"
              >
                <option value="selisih">Selisih Stok (Opname)</option>
                <option value="rusak_kedaluwarsa">Barang Rusak / Kedaluwarsa</option>
              </select>
            </div>

            <div>
              <label class="mb-1 block text-xs font-semibold text-slate-700">
                Alasan Wajib
              </label>
              <input
                v-model="adjustReason"
                type="text"
                autocomplete="off"
                placeholder="Contoh: Hitung fisik / barang rusak"
                class="min-h-[44px] w-full rounded-xl border border-slate-300 px-3 text-base text-slate-900"
              />
            </div>

            <button
              type="submit"
              :disabled="!isOnline || savingAdjust"
              class="min-h-[44px] w-full rounded-xl bg-teal-700 px-4 py-2.5 text-sm font-semibold text-white active:bg-teal-800 disabled:bg-slate-300"
            >
              {{ savingAdjust ? 'Menyimpan...' : 'Simpan Penyesuaian' }}
            </button>
          </form>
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
