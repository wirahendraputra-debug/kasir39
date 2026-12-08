<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { supabase } from '@/lib/supabase'
import type { Purchase, Supplier } from '@/types/logistics'
import type { Product } from '@/types/product'

interface UnitOption {
  label: string
  factor: number
}

interface DraftItem {
  productId: string
  code: string
  name: string
  baseUnit: string
  unitOptions: UnitOption[]
  selectedUnitLabel: string
  conversionFactor: number
  qty: number
  buyPrice: number
}

const suppliers = ref<Supplier[]>([])
const purchases = ref<Purchase[]>([])
const loadingHistory = ref(false)

// Form nota barang masuk
const requestId = ref(crypto.randomUUID())
const supplierId = ref('')
const purchaseDate = ref(new Date().toISOString().slice(0, 10))
const note = ref('')
const draftItems = ref<DraftItem[]>([])

const saving = ref(false)
const formError = ref('')
const successMessage = ref('')

// Pencarian produk
const productQuery = ref('')
const searchResults = ref<Product[]>([])
const searchSelectedIndex = ref(0)
const searching = ref(false)
const productSearchInput = ref<HTMLInputElement | null>(null)
const qtyRefs = ref<HTMLInputElement[]>([])
let searchTimer: ReturnType<typeof setTimeout> | null = null

// Modal detail nota
const detailModalOpen = ref(false)
const selectedPurchase = ref<Purchase | null>(null)

const totalNota = computed(() =>
  draftItems.value.reduce((sum, item) => sum + Number(item.qty || 0) * Number(item.buyPrice || 0), 0)
)

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(value)
}

function setQtyRef(el: unknown, index: number) {
  if (el instanceof HTMLInputElement) {
    qtyRefs.value[index] = el
  }
}

async function fetchSuppliers() {
  const { data } = await supabase
    .from('suppliers')
    .select('id, name, phone, address, is_active, created_at')
    .eq('is_active', true)
    .order('name', { ascending: true })

  suppliers.value = data ?? []
}

async function fetchPurchases() {
  loadingHistory.value = true
  try {
    const { data } = await supabase
      .from('purchases')
      .select(
        'id, supplier_id, date, total, note, request_id, created_at, suppliers(name), purchase_items(id, product_id, qty, buy_price, products(code, name, unit))'
      )
      .order('created_at', { ascending: false })
      .limit(20)

    purchases.value = (data ?? []).map((row) => ({
      ...row,
      total: Number(row.total),
      suppliers: Array.isArray(row.suppliers) ? row.suppliers[0] ?? null : row.suppliers,
      purchase_items: (row.purchase_items ?? []).map((item) => ({
        ...item,
        qty: Number(item.qty),
        buy_price: Number(item.buy_price),
        products: Array.isArray(item.products) ? item.products[0] ?? null : item.products,
      })),
    }))
  } finally {
    loadingHistory.value = false
  }
}

async function searchProducts() {
  const safeKeyword = productQuery.value.replace(/[(),]/g, ' ').trim()
  if (!safeKeyword) {
    searchResults.value = []
    searchSelectedIndex.value = 0
    return
  }

  searching.value = true
  try {
    const { data } = await supabase
      .from('products')
      .select(
        'id, code, name, category_id, unit, buy_price, sell_price, stock, min_stock, is_active, created_at, product_units(id, unit_id, conversion_qty, sell_price, units(name))'
      )
      .eq('is_active', true)
      .or(`name.ilike.%${safeKeyword}%,code.ilike.%${safeKeyword}%`)
      .order('name', { ascending: true })
      .limit(8)

    searchResults.value = (data ?? []).map((row) => ({
      ...row,
      buy_price: Number(row.buy_price),
      sell_price: Number(row.sell_price),
      stock: Number(row.stock),
      min_stock: Number(row.min_stock),
      product_units: (row.product_units ?? []).map((pu) => ({
        ...pu,
        conversion_qty: Number(pu.conversion_qty),
        sell_price: pu.sell_price === null ? null : Number(pu.sell_price),
        units: Array.isArray(pu.units) ? pu.units[0] ?? null : pu.units,
      })),
    }))
    searchSelectedIndex.value = 0
  } finally {
    searching.value = false
  }
}

watch(productQuery, () => {
  if (searchTimer) clearTimeout(searchTimer)
  searchTimer = setTimeout(() => {
    searchProducts()
  }, 200)
})

async function addProductToDraft(product: Product) {
  const existingIdx = draftItems.value.findIndex((i) => i.productId === product.id)
  if (existingIdx >= 0) {
    draftItems.value[existingIdx].qty += 1
    productQuery.value = ''
    searchResults.value = []
    await nextTick()
    qtyRefs.value[existingIdx]?.focus()
    qtyRefs.value[existingIdx]?.select()
    return
  }

  const unitOptions: UnitOption[] = [{ label: product.unit, factor: 1 }]
  for (const pu of product.product_units ?? []) {
    const uName = pu.units?.name
    if (uName && uName.toLowerCase() !== product.unit.toLowerCase()) {
      unitOptions.push({
        label: `${uName} (${pu.conversion_qty} ${product.unit})`,
        factor: pu.conversion_qty,
      })
    }
  }

  draftItems.value.push({
    productId: product.id,
    code: product.code,
    name: product.name,
    baseUnit: product.unit,
    unitOptions,
    selectedUnitLabel: unitOptions[0].label,
    conversionFactor: 1,
    qty: 1,
    buyPrice: product.buy_price,
  })

  productQuery.value = ''
  searchResults.value = []
  await nextTick()
  const lastIdx = draftItems.value.length - 1
  qtyRefs.value[lastIdx]?.focus()
  qtyRefs.value[lastIdx]?.select()
}

function handleUnitChange(item: DraftItem) {
  const matched = item.unitOptions.find((o) => o.label === item.selectedUnitLabel)
  if (!matched) return
  const oldFactor = item.conversionFactor || 1
  const basePrice = item.buyPrice / oldFactor
  item.conversionFactor = matched.factor
  item.buyPrice = Math.round(basePrice * matched.factor)
}

function removeDraftItem(index: number) {
  draftItems.value.splice(index, 1)
}

function handleSearchKeyDown(event: KeyboardEvent) {
  if (event.key === 'ArrowDown') {
    if (searchResults.value.length > 0) {
      event.preventDefault()
      searchSelectedIndex.value = Math.min(
        searchSelectedIndex.value + 1,
        searchResults.value.length - 1
      )
    }
  } else if (event.key === 'ArrowUp') {
    if (searchResults.value.length > 0) {
      event.preventDefault()
      searchSelectedIndex.value = Math.max(searchSelectedIndex.value - 1, 0)
    }
  } else if (event.key === 'Enter') {
    event.preventDefault()
    if (searchTimer) {
      clearTimeout(searchTimer)
      searchTimer = null
    }
    const chosen = searchResults.value[searchSelectedIndex.value]
    if (chosen) {
      addProductToDraft(chosen)
    } else if (productQuery.value.trim()) {
      searchProducts().then(() => {
        if (searchResults.value.length === 1) {
          addProductToDraft(searchResults.value[0])
        }
      })
    }
  }
}

function resetNota() {
  requestId.value = crypto.randomUUID()
  supplierId.value = ''
  purchaseDate.value = new Date().toISOString().slice(0, 10)
  note.value = ''
  draftItems.value = []
  formError.value = ''
  productSearchInput.value?.focus()
}

async function savePurchase() {
  if (saving.value) return
  formError.value = ''
  successMessage.value = ''

  if (draftItems.value.length === 0) {
    formError.value = 'Tambahkan minimal 1 barang masuk sebelum menyimpan.'
    productSearchInput.value?.focus()
    return
  }

  for (const item of draftItems.value) {
    if (Number.isNaN(Number(item.qty)) || Number(item.qty) <= 0) {
      formError.value = `Jumlah untuk "${item.name}" harus lebih dari 0.`
      return
    }
    if (Number.isNaN(Number(item.buyPrice)) || Number(item.buyPrice) < 0) {
      formError.value = `Harga beli untuk "${item.name}" tidak boleh negatif.`
      return
    }
  }

  saving.value = true
  try {
    const itemsPayload = draftItems.value.map((item) => {
      const factor = item.conversionFactor || 1
      const baseQty = Number((Number(item.qty) * factor).toFixed(2))
      const baseBuyPrice = Number((Number(item.buyPrice) / factor).toFixed(2))
      return {
        product_id: item.productId,
        qty: baseQty,
        buy_price: baseBuyPrice,
      }
    })

    const { data, error } = await supabase.rpc('create_purchase', {
      p_request_id: requestId.value,
      p_supplier_id: supplierId.value || null,
      p_date: purchaseDate.value,
      p_note: note.value.trim(),
      p_items: itemsPayload,
    })

    if (error) {
      formError.value = error.message || 'Gagal menyimpan nota barang masuk.'
      return
    }

    const isDuplicate = Boolean((data as { duplicate?: boolean } | null)?.duplicate)
    successMessage.value = isDuplicate
      ? 'Nota sudah tercatat sebelumnya (simpan dobel dicegah).'
      : 'Nota barang masuk berhasil disimpan dan stok bertambah.'

    resetNota()
    await fetchPurchases()
  } catch {
    formError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    saving.value = false
  }
}

function openDetail(purchase: Purchase) {
  selectedPurchase.value = purchase
  detailModalOpen.value = true
}

useKeyboardShortcuts(
  [
    {
      key: 'F4',
      label: 'Cari Produk',
      handler: () => {
        if (!detailModalOpen.value) {
          productSearchInput.value?.focus()
          productSearchInput.value?.select()
        }
      },
    },
    {
      key: 'F2',
      label: 'Simpan Nota',
      handler: () => {
        if (!detailModalOpen.value) savePurchase()
      },
    },
    {
      key: 'Escape',
      label: 'Batal',
      handler: () => {
        if (!detailModalOpen.value && searchResults.value.length > 0) {
          searchResults.value = []
        }
      },
    },
  ],
  [
    { keys: 'Alt+M', label: 'Menu' },
    { keys: 'F4', label: 'Cari Produk' },
    { keys: '↑ / ↓', label: 'Pilih Hasil' },
    { keys: 'Enter', label: 'Tambah / Lanjut' },
    { keys: 'F2', label: 'Simpan Nota' },
    { keys: 'Esc', label: 'Tutup' },
  ]
)

onMounted(async () => {
  productSearchInput.value?.focus()
  await Promise.all([fetchSuppliers(), fetchPurchases()])
})

onUnmounted(() => {
  if (searchTimer) clearTimeout(searchTimer)
})
</script>

<template>
  <section class="space-y-6">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Barang Masuk</h2>
        <p class="text-xs text-slate-600">
          Catat nota pembelian barang dari supplier. Stok dan harga beli produk diperbarui atomik.
        </p>
      </div>
    </div>

    <div
      v-if="formError"
      role="alert"
      class="rounded-md border border-red-200 bg-red-50 px-4 py-2.5 text-sm text-red-700"
    >
      {{ formError }}
    </div>

    <div
      v-if="successMessage"
      role="status"
      class="rounded-md border border-emerald-200 bg-emerald-50 px-4 py-2.5 text-sm text-emerald-800"
    >
      {{ successMessage }}
    </div>

    <div class="space-y-4 rounded-lg border border-slate-200 bg-white p-5 shadow-sm">
      <div class="grid grid-cols-1 gap-3 sm:grid-cols-3">
        <div>
          <label for="nota-supplier" class="block text-xs font-medium text-slate-700">
            Supplier (Opsional)
          </label>
          <select
            id="nota-supplier"
            v-model="supplierId"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
          >
            <option value="">-- Tanpa Supplier --</option>
            <option v-for="s in suppliers" :key="s.id" :value="s.id">{{ s.name }}</option>
          </select>
        </div>

        <div>
          <label for="nota-tanggal" class="block text-xs font-medium text-slate-700">
            Tanggal Nota
          </label>
          <input
            id="nota-tanggal"
            v-model="purchaseDate"
            type="date"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div>
          <label for="nota-catatan" class="block text-xs font-medium text-slate-700">
            Catatan
          </label>
          <input
            id="nota-catatan"
            v-model="note"
            type="text"
            placeholder="Contoh: Nota kulakan pagi"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>
      </div>

      <div class="relative">
        <label for="cari-produk-masuk" class="block text-xs font-medium text-slate-700">
          Tambah Barang (Scan Barcode atau Ketik Nama — F4)
        </label>
        <input
          id="cari-produk-masuk"
          ref="productSearchInput"
          v-model="productQuery"
          type="text"
          placeholder="Ketik nama atau scan barcode lalu Enter..."
          class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          @keydown="handleSearchKeyDown"
        />

        <ul
          v-if="searchResults.length > 0"
          class="absolute z-20 mt-1 max-h-60 w-full overflow-auto rounded-md border border-slate-200 bg-white shadow-lg"
        >
          <li
            v-for="(prod, idx) in searchResults"
            :key="prod.id"
            class="flex cursor-pointer items-center justify-between px-3 py-2 text-sm"
            :class="idx === searchSelectedIndex ? 'bg-blue-50 text-blue-900' : 'hover:bg-slate-50'"
            @click="addProductToDraft(prod)"
          >
            <div>
              <span class="font-mono text-xs text-slate-500">{{ prod.code }}</span>
              <span class="ml-2 font-medium">{{ prod.name }}</span>
            </div>
            <div class="text-xs text-slate-600">
              Stok: {{ prod.stock }} {{ prod.unit }} · Beli: {{ formatCurrency(prod.buy_price) }}
            </div>
          </li>
        </ul>
      </div>

      <div class="overflow-x-auto rounded-md border border-slate-200">
        <table class="min-w-full divide-y divide-slate-200 text-sm">
          <thead class="bg-slate-100 text-xs font-semibold uppercase text-slate-700">
            <tr>
              <th class="px-3 py-2 text-left">Produk</th>
              <th class="w-40 px-3 py-2 text-left">Satuan</th>
              <th class="w-28 px-3 py-2 text-right">Qty</th>
              <th class="w-36 px-3 py-2 text-right">Harga Beli</th>
              <th class="w-36 px-3 py-2 text-right">Subtotal</th>
              <th class="w-20 px-3 py-2 text-right">Aksi</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-200 bg-white">
            <tr v-if="draftItems.length === 0">
              <td colspan="6" class="px-3 py-6 text-center text-xs text-slate-500">
                Belum ada barang di nota. Scan atau cari produk di atas.
              </td>
            </tr>
            <tr v-for="(item, idx) in draftItems" :key="item.productId">
              <td class="px-3 py-2">
                <div class="font-medium text-slate-900">{{ item.name }}</div>
                <div class="font-mono text-xs text-slate-500">{{ item.code }}</div>
              </td>
              <td class="px-3 py-2">
                <select
                  v-model="item.selectedUnitLabel"
                  class="w-full rounded border border-slate-300 bg-white px-2 py-1 text-xs"
                  @change="handleUnitChange(item)"
                >
                  <option v-for="opt in item.unitOptions" :key="opt.label" :value="opt.label">
                    {{ opt.label }}
                  </option>
                </select>
              </td>
              <td class="px-3 py-2">
                <input
                  :ref="(el) => setQtyRef(el, idx)"
                  v-model.number="item.qty"
                  type="number"
                  min="0.01"
                  step="any"
                  class="w-full rounded border border-slate-300 px-2 py-1 text-right text-sm"
                  @keydown.enter.prevent="productSearchInput?.focus()"
                />
              </td>
              <td class="px-3 py-2">
                <input
                  v-model.number="item.buyPrice"
                  type="number"
                  min="0"
                  step="1"
                  class="w-full rounded border border-slate-300 px-2 py-1 text-right text-sm"
                  @keydown.enter.prevent="productSearchInput?.focus()"
                />
              </td>
              <td class="px-3 py-2 text-right font-semibold text-slate-900">
                {{ formatCurrency(Number(item.qty || 0) * Number(item.buyPrice || 0)) }}
              </td>
              <td class="px-3 py-2 text-right">
                <button
                  type="button"
                  class="rounded border border-red-200 bg-red-50 px-2 py-1 text-xs font-medium text-red-700 hover:bg-red-100"
                  @click="removeDraftItem(idx)"
                >
                  Hapus
                </button>
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <div class="flex flex-wrap items-center justify-between gap-3 pt-1">
        <div class="text-sm text-slate-700">
          Total Nota:
          <strong class="ml-1 text-lg font-bold text-slate-900">
            {{ formatCurrency(totalNota) }}
          </strong>
        </div>

        <div class="flex items-center gap-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="resetNota"
          >
            Reset
          </button>
          <button
            type="button"
            :disabled="saving || draftItems.length === 0"
            class="rounded-md bg-blue-600 px-5 py-2 text-sm font-semibold text-white hover:bg-blue-700 disabled:cursor-not-allowed disabled:opacity-50"
            @click="savePurchase"
          >
            {{ saving ? 'Menyimpan...' : 'Simpan Barang Masuk (F2)' }}
          </button>
        </div>
      </div>
    </div>

    <div class="space-y-2">
      <h3 class="text-base font-bold text-slate-900">Riwayat Barang Masuk Terbaru</h3>
      <div class="overflow-hidden rounded-lg border border-slate-200 bg-white shadow-sm">
        <table class="min-w-full divide-y divide-slate-200 text-sm">
          <thead class="bg-slate-100 text-xs font-semibold uppercase text-slate-700">
            <tr>
              <th class="px-4 py-2.5 text-left">Tanggal</th>
              <th class="px-4 py-2.5 text-left">Supplier</th>
              <th class="px-4 py-2.5 text-left">Catatan</th>
              <th class="px-4 py-2.5 text-right">Total</th>
              <th class="w-24 px-4 py-2.5 text-right">Detail</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-200 bg-white">
            <tr v-if="loadingHistory">
              <td colspan="5" class="px-4 py-6 text-center text-xs text-slate-500">
                Memuat riwayat...
              </td>
            </tr>
            <tr v-else-if="purchases.length === 0">
              <td colspan="5" class="px-4 py-6 text-center text-xs text-slate-500">
                Belum ada nota barang masuk.
              </td>
            </tr>
            <tr v-for="p in purchases" v-else :key="p.id" class="hover:bg-slate-50">
              <td class="px-4 py-2.5 text-slate-800">{{ p.date }}</td>
              <td class="px-4 py-2.5 text-slate-700">{{ p.suppliers?.name ?? '-' }}</td>
              <td class="px-4 py-2.5 text-slate-600">{{ p.note || '-' }}</td>
              <td class="px-4 py-2.5 text-right font-semibold text-slate-900">
                {{ formatCurrency(p.total) }}
              </td>
              <td class="px-4 py-2.5 text-right">
                <button
                  type="button"
                  class="rounded border border-slate-300 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
                  @click="openDetail(p)"
                >
                  Lihat
                </button>
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </div>

    <BaseModal v-model="detailModalOpen" title="Detail Nota Barang Masuk" max-width="max-w-2xl">
      <div v-if="selectedPurchase" class="space-y-3 text-sm">
        <div class="grid grid-cols-2 gap-2 rounded bg-slate-50 p-3 text-xs text-slate-700">
          <div>Tanggal: <strong>{{ selectedPurchase.date }}</strong></div>
          <div>Supplier: <strong>{{ selectedPurchase.suppliers?.name ?? '-' }}</strong></div>
          <div class="col-span-2">Catatan: {{ selectedPurchase.note || '-' }}</div>
        </div>

        <table class="min-w-full divide-y divide-slate-200 border border-slate-200 text-xs">
          <thead class="bg-slate-100 font-semibold text-slate-700">
            <tr>
              <th class="px-3 py-2 text-left">Produk</th>
              <th class="px-3 py-2 text-right">Qty (Satuan Dasar)</th>
              <th class="px-3 py-2 text-right">Harga Beli</th>
              <th class="px-3 py-2 text-right">Subtotal</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-200 bg-white">
            <tr v-for="item in selectedPurchase.purchase_items ?? []" :key="item.id">
              <td class="px-3 py-2">
                {{ item.products?.name ?? '-' }}
                <span class="ml-1 font-mono text-slate-500">({{ item.products?.code }})</span>
              </td>
              <td class="px-3 py-2 text-right">
                {{ item.qty }} {{ item.products?.unit ?? '' }}
              </td>
              <td class="px-3 py-2 text-right">{{ formatCurrency(item.buy_price) }}</td>
              <td class="px-3 py-2 text-right font-semibold">
                {{ formatCurrency(item.qty * item.buy_price) }}
              </td>
            </tr>
          </tbody>
        </table>

        <div class="flex justify-between border-t border-slate-200 pt-2 font-semibold">
          <span>Total</span>
          <span>{{ formatCurrency(selectedPurchase.total) }}</span>
        </div>
      </div>
    </BaseModal>
  </section>
</template>

