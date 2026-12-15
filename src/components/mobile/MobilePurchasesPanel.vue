<script setup lang="ts">
import { computed, onMounted, ref, watch } from 'vue'
import BarcodeScanner from '@/components/BarcodeScanner.vue'
import { useOnlineStatus } from '@/composables/useOnlineStatus'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import type { DiscountType, PpnMode, Supplier } from '@/types/logistics'
import type { Product } from '@/types/product'
import { calculatePurchasePricing } from '@/utils/purchasePricing'

interface MobileDraftItem {
  productId: string
  code: string
  name: string
  unit: string
  qty: number
  buyPrice: number
  discountType: DiscountType | null
  discountValue: number
}

const { isOnline } = useOnlineStatus()
const { showToast } = useToast()

function getMakassarToday(): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Makassar',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(new Date())
}

function addDays(dateStr: string, days: number): string {
  if (!dateStr) return ''
  const [y, m, d] = dateStr.split('-').map(Number)
  const dt = new Date(y, (m || 1) - 1, d || 1)
  dt.setDate(dt.getDate() + (days || 0))
  return `${dt.getFullYear()}-${String(dt.getMonth() + 1).padStart(2, '0')}-${String(dt.getDate()).padStart(2, '0')}`
}

const suppliers = ref<Supplier[]>([])
const requestId = ref(crypto.randomUUID())
const supplierId = ref('')
const purchaseDate = ref(getMakassarToday())
const dueDate = ref(getMakassarToday())
const dueDateManual = ref(false)
const supplierInvoiceNo = ref('')
const note = ref('')

const notaDiscountType = ref<DiscountType | null>(null)
const notaDiscountValue = ref<number>(0)
const ppnMode = ref<PpnMode>('tanpa')
const ppnDefaultRate = ref<number>(11)
const ppnRate = ref<number>(11)

const draftItems = ref<MobileDraftItem[]>([])
const searchQuery = ref('')
const searchResults = ref<Product[]>([])
const searching = ref(false)
const scannerOpen = ref(false)
const saving = ref(false)
const summaryExpanded = ref(false)
let searchTimer: ReturnType<typeof setTimeout> | null = null

const pricing = computed(() =>
  calculatePurchasePricing({
    items: draftItems.value.map((i) => ({
      qty: Number(i.qty || 0),
      buyPrice: Number(i.buyPrice || 0),
      discountType: i.discountType,
      discountValue: Number(i.discountValue || 0),
    })),
    discountType: notaDiscountType.value,
    discountValue: Number(notaDiscountValue.value || 0),
    ppnMode: ppnMode.value,
    ppnRate: Number(ppnRate.value || 0),
  })
)

function formatRupiah(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(Number(value || 0))
}

function syncDueDateFromSupplier() {
  if (dueDateManual.value) return
  const sup = suppliers.value.find((s) => s.id === supplierId.value)
  dueDate.value = addDays(purchaseDate.value, sup?.payment_term_days ?? 0)
}

watch([supplierId, purchaseDate], syncDueDateFromSupplier)

async function fetchInitial() {
  try {
    const [{ data: supData }, { data: settingsData }] = await Promise.all([
      supabase
        .from('suppliers')
        .select('id, name, phone, address, payment_term_days, is_active, created_at')
        .eq('is_active', true)
        .order('name', { ascending: true }),
      supabase.from('app_settings').select('ppn_default_rate').maybeSingle(),
    ])
    suppliers.value = (supData ?? []) as Supplier[]
    if (settingsData) {
      ppnDefaultRate.value = Number(settingsData.ppn_default_rate ?? 11)
      ppnRate.value = ppnDefaultRate.value
    }
  } catch {
    showToast('Gagal memuat data supplier.', 'error')
  }
}

async function runSearch() {
  const kw = searchQuery.value.trim().replace(/[(),]/g, ' ')
  if (!kw) {
    searchResults.value = []
    return
  }
  searching.value = true
  try {
    const { data, error } = await supabase
      .from('products')
      .select('id, code, name, category_id, unit, buy_price, sell_price, stock, min_stock, is_active, created_at')
      .eq('is_active', true)
      .or(`name.ilike.%${kw}%,code.ilike.%${kw}%`)
      .order('name', { ascending: true })
      .limit(12)

    if (error) {
      showToast('Gagal mencari produk.', 'error')
      return
    }
    searchResults.value = (data ?? []) as Product[]
  } finally {
    searching.value = false
  }
}

watch(searchQuery, () => {
  if (searchTimer) clearTimeout(searchTimer)
  searchTimer = setTimeout(() => {
    void runSearch()
  }, 220)
})

function addProductToDraft(product: Product) {
  const existing = draftItems.value.find((d) => d.productId === product.id)
  if (existing) {
    existing.qty = Number((Number(existing.qty) + 1).toFixed(2))
  } else {
    draftItems.value.push({
      productId: product.id,
      code: product.code,
      name: product.name,
      unit: product.unit,
      qty: 1,
      buyPrice: Number(product.buy_price || 0),
      discountType: null,
      discountValue: 0,
    })
  }
  searchQuery.value = ''
  searchResults.value = []
  showToast(`${product.name} ditambahkan`, 'success')
}

async function onBarcodeDetected(code: string) {
  const clean = code.trim()
  if (!clean) return

  const { data, error } = await supabase
    .from('products')
    .select('id, code, name, category_id, unit, buy_price, sell_price, stock, min_stock, is_active, created_at')
    .eq('is_active', true)
    .eq('code', clean)
    .maybeSingle()

  if (error) {
    showToast('Gagal mencari barang dari kode.', 'error')
    return
  }

  if (!data) {
    showToast('Barang belum terdaftar', 'error')
    return
  }

  addProductToDraft(data as Product)
}

function stepQty(item: MobileDraftItem, delta: number) {
  const next = Math.max(0.01, Number((Number(item.qty || 0) + delta).toFixed(2)))
  item.qty = next
}

function removeItem(index: number) {
  draftItems.value.splice(index, 1)
}

function resetForm() {
  requestId.value = crypto.randomUUID()
  supplierId.value = ''
  purchaseDate.value = getMakassarToday()
  dueDateManual.value = false
  dueDate.value = purchaseDate.value
  supplierInvoiceNo.value = ''
  note.value = ''
  notaDiscountType.value = null
  notaDiscountValue.value = 0
  ppnMode.value = 'tanpa'
  ppnRate.value = ppnDefaultRate.value
  draftItems.value = []
}

async function savePurchase() {
  if (saving.value) return
  if (!isOnline.value) {
    showToast('Barang masuk di HP hanya tersedia saat online.', 'error')
    return
  }
  if (draftItems.value.length === 0) {
    showToast('Tambahkan minimal 1 barang terlebih dahulu.', 'error')
    return
  }
  for (const item of draftItems.value) {
    if (Number.isNaN(Number(item.qty)) || Number(item.qty) <= 0) {
      showToast(`Jumlah untuk "${item.name}" harus lebih dari 0.`, 'error')
      return
    }
    if (Number.isNaN(Number(item.buyPrice)) || Number(item.buyPrice) < 0) {
      showToast(`Harga beli untuk "${item.name}" tidak boleh negatif.`, 'error')
      return
    }
  }
  if (pricing.value.error) {
    showToast(pricing.value.error, 'error')
    return
  }

  saving.value = true
  try {
    const itemsPayload = draftItems.value.map((i) => ({
      product_id: i.productId,
      qty: Number(i.qty),
      buy_price: Number(i.buyPrice),
      discount_type: i.discountType,
      discount_value: i.discountType ? Number(i.discountValue || 0) : 0,
    }))

    const { data, error } = await supabase.rpc('create_purchase', {
      p_request_id: requestId.value,
      p_supplier_id: supplierId.value || null,
      p_date: purchaseDate.value,
      p_note: note.value.trim(),
      p_items: itemsPayload,
      p_supplier_invoice_no: supplierInvoiceNo.value.trim(),
      p_due_date: dueDate.value || purchaseDate.value,
      p_discount_type: notaDiscountType.value,
      p_discount_value: notaDiscountType.value ? Number(notaDiscountValue.value || 0) : 0,
      p_ppn_mode: ppnMode.value,
      p_ppn_rate: ppnMode.value === 'tanpa' ? 0 : Number(ppnRate.value || 0),
      p_supplier_tax_invoice_no: '',
    })

    if (error) {
      showToast(error.message || 'Gagal menyimpan nota barang masuk.', 'error')
      return
    }

    const res = data as { duplicate?: boolean } | null
    showToast(
      res?.duplicate
        ? 'Nota sudah tercatat sebelumnya.'
        : 'Nota barang masuk berhasil disimpan.',
      'success'
    )
    resetForm()
  } catch {
    showToast('Koneksi gagal saat menyimpan nota. Data tetap tersimpan di form.', 'error')
  } finally {
    saving.value = false
  }
}

onMounted(fetchInitial)
</script>

<template>
  <div class="space-y-4 pb-44">
    <div
      v-if="!isOnline"
      class="rounded-2xl border border-red-200 bg-red-50 p-3 text-xs font-medium text-red-700"
    >
      Anda sedang offline. Barang masuk di HP hanya bisa disimpan saat koneksi internet tersedia.
    </div>

    <!-- Header Nota -->
    <div class="rounded-2xl border border-slate-200 bg-white p-3.5 shadow-sm space-y-3">
      <div>
        <label class="mb-1 block text-xs font-semibold text-slate-700">Supplier (Opsional)</label>
        <select
          v-model="supplierId"
          class="min-h-[44px] w-full rounded-xl border border-slate-300 bg-white px-3 text-base text-slate-900"
        >
          <option value="">-- Tanpa Supplier --</option>
          <option v-for="s in suppliers" :key="s.id" :value="s.id">
            {{ s.name }} (Tempo {{ s.payment_term_days }} hr)
          </option>
        </select>
      </div>

      <div class="grid grid-cols-2 gap-2.5">
        <div>
          <label class="mb-1 block text-xs font-semibold text-slate-700">Tanggal Nota</label>
          <input
            v-model="purchaseDate"
            type="date"
            class="min-h-[44px] w-full rounded-xl border border-slate-300 px-3 text-base text-slate-900"
          />
        </div>
        <div>
          <label class="mb-1 block text-xs font-semibold text-slate-700">Jatuh Tempo</label>
          <input
            v-model="dueDate"
            type="date"
            class="min-h-[44px] w-full rounded-xl border border-slate-300 px-3 text-base text-slate-900"
            @input="dueDateManual = true"
          />
        </div>
      </div>

      <div>
        <label class="mb-1 block text-xs font-semibold text-slate-700">No. Faktur Supplier</label>
        <input
          v-model="supplierInvoiceNo"
          type="text"
          autocomplete="off"
          placeholder="Opsional, misal: INV-001"
          class="min-h-[44px] w-full rounded-xl border border-slate-300 px-3 text-base text-slate-900"
        />
      </div>
    </div>

    <!-- Tambah Barang: Cari atau Scan -->
    <div class="space-y-2">
      <div class="flex gap-2">
        <input
          v-model="searchQuery"
          type="search"
          autocomplete="off"
          placeholder="Cari nama atau kode barang..."
          class="min-h-[44px] min-w-0 flex-1 rounded-xl border border-slate-300 bg-white px-3.5 text-base text-slate-900 shadow-sm"
        />
        <button
          type="button"
          class="inline-flex min-h-[44px] shrink-0 items-center gap-1.5 rounded-xl bg-teal-700 px-3.5 text-sm font-semibold text-white shadow-sm active:bg-teal-800"
          @click="scannerOpen = true"
        >
          Scan
        </button>
      </div>

      <div
        v-if="searchResults.length > 0"
        class="divide-y divide-slate-100 rounded-xl border border-slate-200 bg-white shadow-md"
      >
        <button
          v-for="p in searchResults"
          :key="p.id"
          type="button"
          class="flex min-h-[48px] w-full items-center justify-between px-3.5 py-2 text-left active:bg-teal-50"
          @click="addProductToDraft(p)"
        >
          <div class="min-w-0 pr-2">
            <div class="truncate text-sm font-semibold text-slate-900">{{ p.name }}</div>
            <div class="font-mono text-[11px] text-slate-500">{{ p.code }} · Stok {{ p.stock }}</div>
          </div>
          <span class="shrink-0 text-xs font-bold text-teal-700">+ Tambah</span>
        </button>
      </div>
      <div v-else-if="searching" class="px-2 text-xs text-slate-500">Mencari barang...</div>
    </div>

    <!-- Daftar Item -->
    <div class="space-y-2.5">
      <div
        v-if="draftItems.length === 0"
        class="rounded-2xl border border-dashed border-slate-300 bg-white p-6 text-center text-xs text-slate-400"
      >
        Belum ada barang di nota. Gunakan pencarian atau tombol Scan di atas.
      </div>

      <div
        v-for="(item, idx) in draftItems"
        :key="item.productId"
        class="rounded-2xl border border-slate-200 bg-white p-3.5 shadow-sm space-y-3"
      >
        <div class="flex items-start justify-between gap-2">
          <div class="min-w-0">
            <div class="text-sm font-bold text-slate-900">{{ item.name }}</div>
            <div class="font-mono text-[11px] text-slate-500">{{ item.code }} ({{ item.unit }})</div>
          </div>
          <button
            type="button"
            class="min-h-[44px] rounded-xl px-2.5 text-xs font-semibold text-red-600 active:bg-red-50"
            @click="removeItem(idx)"
          >
            Hapus
          </button>
        </div>

        <!-- Stepper Jumlah -->
        <div class="flex items-center justify-between gap-2">
          <span class="text-xs font-semibold text-slate-600">Jumlah</span>
          <div class="flex items-center gap-1.5">
            <button
              type="button"
              class="flex h-11 w-11 items-center justify-center rounded-xl border border-slate-300 bg-slate-50 text-lg font-bold text-slate-700 active:bg-slate-200"
              @click="stepQty(item, -1)"
            >
              -
            </button>
            <input
              v-model.number="item.qty"
              type="number"
              inputmode="decimal"
              autocomplete="off"
              min="0.01"
              step="any"
              class="min-h-[44px] w-20 rounded-xl border border-slate-300 px-2 text-center text-base font-bold text-slate-900"
            />
            <button
              type="button"
              class="flex h-11 w-11 items-center justify-center rounded-xl border border-slate-300 bg-slate-50 text-lg font-bold text-slate-700 active:bg-slate-200"
              @click="stepQty(item, 1)"
            >
              +
            </button>
          </div>
        </div>

        <!-- Harga Beli & Diskon Item -->
        <div class="grid grid-cols-2 gap-2.5">
          <div>
            <label class="mb-1 block text-[11px] font-semibold text-slate-600">Harga Beli (Rp)</label>
            <input
              v-model.number="item.buyPrice"
              type="number"
              inputmode="decimal"
              autocomplete="off"
              min="0"
              step="any"
              class="min-h-[44px] w-full rounded-xl border border-slate-300 px-3 text-right text-base text-slate-900"
            />
          </div>
          <div>
            <label class="mb-1 block text-[11px] font-semibold text-slate-600">Diskon Item</label>
            <div class="flex gap-1">
              <select
                v-model="item.discountType"
                class="min-h-[44px] rounded-xl border border-slate-300 bg-white px-2 text-sm text-slate-800"
              >
                <option :value="null">-</option>
                <option value="persen">%</option>
                <option value="nominal">Rp</option>
              </select>
              <input
                v-if="item.discountType"
                v-model.number="item.discountValue"
                type="number"
                inputmode="decimal"
                autocomplete="off"
                min="0"
                step="any"
                class="min-h-[44px] min-w-0 flex-1 rounded-xl border border-slate-300 px-2 text-right text-base text-slate-900"
              />
            </div>
          </div>
        </div>

        <div class="flex items-center justify-between border-t border-slate-100 pt-2 text-xs">
          <span class="text-slate-500">Total Baris</span>
          <span class="font-bold text-slate-900">
            {{ formatRupiah(pricing.items[idx]?.lineTotal ?? 0) }}
          </span>
        </div>
      </div>
    </div>

    <!-- Pemindai Barcode Kamera -->
    <BarcodeScanner
      v-model="scannerOpen"
      title="Scan Barang Masuk"
      :close-on-detect="false"
      @detected="onBarcodeDetected"
    />

    <!-- Ringkasan Bawah Tetap Terlihat (Sticky di atas bottom nav) -->
    <div class="safe-area-bottom fixed inset-x-0 bottom-[52px] z-20 border-t border-slate-200 bg-white px-3 py-2.5 shadow-[0_-4px_12px_rgba(0,0,0,0.06)]">
      <div v-if="summaryExpanded" class="mb-2.5 space-y-2 border-b border-slate-200 pb-2.5 text-xs">
        <div class="grid grid-cols-2 gap-2">
          <div>
            <label class="mb-1 block text-[11px] font-semibold text-slate-600">Diskon Nota</label>
            <div class="flex gap-1">
              <select
                v-model="notaDiscountType"
                class="min-h-[44px] rounded-xl border border-slate-300 bg-white px-2 text-sm"
              >
                <option :value="null">Tanpa</option>
                <option value="persen">%</option>
                <option value="nominal">Rp</option>
              </select>
              <input
                v-if="notaDiscountType"
                v-model.number="notaDiscountValue"
                type="number"
                inputmode="decimal"
                autocomplete="off"
                min="0"
                class="min-h-[44px] min-w-0 flex-1 rounded-xl border border-slate-300 px-2 text-right text-base"
              />
            </div>
          </div>

          <div>
            <label class="mb-1 block text-[11px] font-semibold text-slate-600">Mode &amp; Tarif PPN</label>
            <div class="flex gap-1">
              <select
                v-model="ppnMode"
                class="min-h-[44px] flex-1 rounded-xl border border-slate-300 bg-white px-2 text-sm"
              >
                <option value="tanpa">Tanpa</option>
                <option value="exclude">Exclude</option>
                <option value="include">Include</option>
              </select>
              <input
                v-if="ppnMode !== 'tanpa'"
                v-model.number="ppnRate"
                type="number"
                inputmode="decimal"
                autocomplete="off"
                min="0"
                max="100"
                class="min-h-[44px] w-16 rounded-xl border border-slate-300 px-2 text-right text-base"
              />
            </div>
          </div>
        </div>

        <div class="grid grid-cols-2 gap-x-4 gap-y-1 text-slate-600">
          <div class="flex justify-between">
            <span>Subtotal</span>
            <span class="font-semibold text-slate-900">{{ formatRupiah(pricing.subtotal) }}</span>
          </div>
          <div class="flex justify-between">
            <span>Diskon Nota</span>
            <span class="font-semibold text-red-700">-{{ formatRupiah(pricing.discountAmount) }}</span>
          </div>
          <div class="flex justify-between">
            <span>DPP</span>
            <span class="font-semibold text-slate-900">{{ formatRupiah(pricing.dpp) }}</span>
          </div>
          <div class="flex justify-between">
            <span>PPN</span>
            <span class="font-semibold text-slate-900">{{ formatRupiah(pricing.ppnAmount) }}</span>
          </div>
        </div>
      </div>

      <div class="flex items-center justify-between gap-3">
        <button
          type="button"
          class="min-h-[44px] text-left"
          @click="summaryExpanded = !summaryExpanded"
        >
          <div class="text-[11px] text-slate-500">
            Total ({{ draftItems.length }} item) · {{ summaryExpanded ? 'Tutup rincian ▼' : 'Rincian PPN/Diskon ▲' }}
          </div>
          <div class="text-lg font-extrabold text-teal-800 tabular-nums">
            {{ formatRupiah(pricing.total) }}
          </div>
        </button>

        <button
          type="button"
          :disabled="!isOnline || saving || draftItems.length === 0 || Boolean(pricing.error)"
          class="min-h-[48px] shrink-0 rounded-xl bg-teal-700 px-5 text-sm font-bold text-white shadow-sm active:bg-teal-800 disabled:bg-slate-300"
          @click="savePurchase"
        >
          {{ saving ? 'Menyimpan...' : 'Simpan Nota' }}
        </button>
      </div>
    </div>
  </div>
</template>

