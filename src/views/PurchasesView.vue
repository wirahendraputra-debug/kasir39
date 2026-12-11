<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import { parseOnlyQtyCommand, parseQtyAndKeyword } from '@/utils/qtyPrefix'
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
const supplierQuery = ref('')
const supplierDropdownOpen = ref(false)
const supplierSelectedIndex = ref(0)
const purchaseDate = ref(new Date().toISOString().slice(0, 10))
const note = ref('')
const draftItems = ref<DraftItem[]>([])

const saving = ref(false)
const formError = ref('')
const successMessage = ref('')
const { showToast } = useToast()

watch(formError, (msg) => {
  if (msg) {
    showToast(msg, 'error')
    formError.value = ''
  }
})

watch(successMessage, (msg) => {
  if (msg) {
    showToast(msg, 'success')
    successMessage.value = ''
  }
})

// Pencarian produk
const productQuery = ref('')
const pendingQty = ref(1)
const searchResults = ref<Product[]>([])
const searchSelectedIndex = ref(0)
const searching = ref(false)
const productSearchInput = ref<HTMLInputElement | null>(null)
const supplierInput = ref<HTMLInputElement | null>(null)
const dateInput = ref<HTMLInputElement | null>(null)
const noteInput = ref<HTMLInputElement | null>(null)
const selectedDraftIndex = ref(-1)
const draftRowRefs = ref<HTMLTableRowElement[]>([])
const supplierOptionRefs = ref<HTMLLIElement[]>([])
const searchResultRefs = ref<HTMLLIElement[]>([])
const unitRefs = ref<HTMLSelectElement[]>([])
const qtyRefs = ref<HTMLInputElement[]>([])
const priceRefs = ref<HTMLInputElement[]>([])
let searchTimer: ReturnType<typeof setTimeout> | null = null

// Modal detail nota
const detailModalOpen = ref(false)
const selectedPurchase = ref<Purchase | null>(null)

const totalNota = computed(() =>
  draftItems.value.reduce((sum, item) => sum + Number(item.qty || 0) * Number(item.buyPrice || 0), 0)
)

interface SupplierOption {
  id: string
  name: string
}

const filteredSupplierOptions = computed<SupplierOption[]>(() => {
  const kw = supplierQuery.value.trim().toLowerCase()
  const matched = suppliers.value
    .filter((s) => !kw || s.name.toLowerCase().includes(kw))
    .map((s) => ({ id: s.id, name: s.name }))
  return [{ id: '', name: '-- Tanpa Supplier --' }, ...matched]
})

function openSupplierDropdown() {
  supplierDropdownOpen.value = true
  const idx = filteredSupplierOptions.value.findIndex((o) => o.id === supplierId.value)
  supplierSelectedIndex.value = idx >= 0 ? idx : 0
}

function chooseSupplierOption(opt: SupplierOption) {
  supplierId.value = opt.id
  supplierQuery.value = opt.id ? opt.name : ''
  supplierDropdownOpen.value = false
  dateInput.value?.focus()
}

function handleSupplierBlur() {
  setTimeout(() => {
    supplierDropdownOpen.value = false
    const current = suppliers.value.find((s) => s.id === supplierId.value)
    if (!supplierQuery.value.trim()) {
      supplierId.value = ''
    } else if (current) {
      supplierQuery.value = current.name
    } else {
      supplierId.value = ''
      supplierQuery.value = ''
    }
  }, 150)
}

function handleSupplierKeyDown(event: KeyboardEvent) {
  if (event.key === 'ArrowDown') {
    event.preventDefault()
    if (!supplierDropdownOpen.value) {
      openSupplierDropdown()
      return
    }
    supplierSelectedIndex.value = Math.min(
      supplierSelectedIndex.value + 1,
      filteredSupplierOptions.value.length - 1
    )
  } else if (event.key === 'ArrowUp') {
    event.preventDefault()
    if (!supplierDropdownOpen.value) {
      openSupplierDropdown()
      return
    }
    supplierSelectedIndex.value = Math.max(supplierSelectedIndex.value - 1, 0)
  } else if (event.key === 'Enter') {
    event.preventDefault()
    const chosen = filteredSupplierOptions.value[supplierSelectedIndex.value]
    if (supplierDropdownOpen.value && chosen) {
      chooseSupplierOption(chosen)
    } else {
      supplierDropdownOpen.value = false
      dateInput.value?.focus()
    }
  } else if (event.key === 'Escape') {
    supplierDropdownOpen.value = false
    const current = suppliers.value.find((s) => s.id === supplierId.value)
    supplierQuery.value = current ? current.name : ''
  }
}

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(value)
}

function setDraftRowRef(el: unknown, index: number) {
  if (el instanceof HTMLTableRowElement) {
    draftRowRefs.value[index] = el
  }
}

watch(selectedDraftIndex, async (idx) => {
  if (idx < 0 || idx >= draftItems.value.length) return
  await nextTick()
  draftRowRefs.value[idx]?.scrollIntoView({ block: 'nearest' })
})

function setSupplierOptionRef(el: unknown, index: number) {
  if (el instanceof HTMLLIElement) {
    supplierOptionRefs.value[index] = el
  }
}

watch(supplierSelectedIndex, async (idx) => {
  if (!supplierDropdownOpen.value || idx < 0 || idx >= filteredSupplierOptions.value.length) return
  await nextTick()
  supplierOptionRefs.value[idx]?.scrollIntoView({ block: 'nearest' })
})

function setSearchResultRef(el: unknown, index: number) {
  if (el instanceof HTMLLIElement) {
    searchResultRefs.value[index] = el
  }
}

watch(searchSelectedIndex, async (idx) => {
  if (idx < 0 || idx >= searchResults.value.length) return
  await nextTick()
  searchResultRefs.value[idx]?.scrollIntoView({ block: 'nearest' })
})

function setUnitRef(el: unknown, index: number) {
  if (el instanceof HTMLSelectElement) {
    unitRefs.value[index] = el
  }
}

function setQtyRef(el: unknown, index: number) {
  if (el instanceof HTMLInputElement) {
    qtyRefs.value[index] = el
  }
}

function setPriceRef(el: unknown, index: number) {
  if (el instanceof HTMLInputElement) {
    priceRefs.value[index] = el
  }
}

function focusDraftRow(index: number) {
  if (index < 0 || index >= draftItems.value.length) return
  selectedDraftIndex.value = index
  nextTick(() => {
    unitRefs.value[index]?.focus()
  })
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
  const { keyword } = parseQtyAndKeyword(productQuery.value)
  const safeKeyword = keyword.replace(/[(),]/g, ' ').trim()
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

watch(productQuery, (val) => {
  if (searchTimer) clearTimeout(searchTimer)
  if (!val.trim() || parseOnlyQtyCommand(val) !== null) {
    searchResults.value = []
    searchSelectedIndex.value = 0
    return
  }
  searchTimer = setTimeout(() => {
    searchProducts()
  }, 200)
})

async function addProductToDraft(product: Product, overrideQty?: number) {
  const parsedFromQuery = parseQtyAndKeyword(productQuery.value)
  const qtyToAdd =
    overrideQty ??
    parsedFromQuery.qty ??
    (Number(pendingQty.value) > 0 ? Number(pendingQty.value) : 1)

  const existingIdx = draftItems.value.findIndex((i) => i.productId === product.id)
  if (existingIdx >= 0) {
    draftItems.value[existingIdx].qty = Number(
      (draftItems.value[existingIdx].qty + qtyToAdd).toFixed(2)
    )
    selectedDraftIndex.value = existingIdx
    productQuery.value = ''
    searchResults.value = []
    pendingQty.value = 1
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
    qty: qtyToAdd,
    buyPrice: product.buy_price,
  })

  productQuery.value = ''
  searchResults.value = []
  pendingQty.value = 1
  await nextTick()
  const lastIdx = draftItems.value.length - 1
  selectedDraftIndex.value = lastIdx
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
  if (draftItems.value.length === 0) {
    selectedDraftIndex.value = -1
  } else if (selectedDraftIndex.value >= draftItems.value.length) {
    selectedDraftIndex.value = draftItems.value.length - 1
  }
}

async function handleSearchKeyDown(event: KeyboardEvent) {
  if (event.key === 'ArrowDown') {
    event.preventDefault()
    if (searchResults.value.length > 0) {
      searchSelectedIndex.value = Math.min(
        searchSelectedIndex.value + 1,
        searchResults.value.length - 1
      )
    } else if (draftItems.value.length > 0) {
      selectedDraftIndex.value = Math.min(
        selectedDraftIndex.value + 1,
        draftItems.value.length - 1
      )
    }
  } else if (event.key === 'ArrowUp') {
    event.preventDefault()
    if (searchResults.value.length > 0) {
      searchSelectedIndex.value = Math.max(searchSelectedIndex.value - 1, 0)
    } else if (draftItems.value.length > 0) {
      selectedDraftIndex.value = Math.max(selectedDraftIndex.value - 1, 0)
    }
  } else if (event.key === 'Enter') {
    event.preventDefault()
    const raw = productQuery.value.trim()
    if (!raw) return

    const onlyQty = parseOnlyQtyCommand(raw)
    if (onlyQty !== null) {
      pendingQty.value = onlyQty
      productQuery.value = ''
      searchResults.value = []
      productSearchInput.value?.focus()
      return
    }

    if (searchTimer) {
      clearTimeout(searchTimer)
      searchTimer = null
    }

    const { qty: prefixQty, keyword } = parseQtyAndKeyword(raw)
    if (searchResults.value.length === 0) {
      await searchProducts()
    }

    const exactCodeMatch = searchResults.value.find(
      (p) => p.code.trim().toLowerCase() === keyword.toLowerCase()
    )
    if (exactCodeMatch) {
      addProductToDraft(exactCodeMatch, prefixQty ?? undefined)
      return
    }

    const chosen = searchResults.value[searchSelectedIndex.value]
    if (chosen) {
      addProductToDraft(chosen, prefixQty ?? undefined)
    }
  }
}

function resetNota() {
  requestId.value = crypto.randomUUID()
  supplierId.value = ''
  supplierQuery.value = ''
  supplierDropdownOpen.value = false
  purchaseDate.value = new Date().toISOString().slice(0, 10)
  note.value = ''
  draftItems.value = []
  selectedDraftIndex.value = -1
  pendingQty.value = 1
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
      key: 'F6',
      label: 'Info Nota',
      handler: () => {
        if (!detailModalOpen.value) {
          supplierInput.value?.focus()
          supplierInput.value?.select()
        }
      },
    },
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
      key: 'F3',
      label: 'Edit Baris',
      handler: () => {
        if (!detailModalOpen.value && draftItems.value.length > 0) {
          const idx = selectedDraftIndex.value >= 0 ? selectedDraftIndex.value : 0
          focusDraftRow(idx)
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
      key: 'ArrowUp',
      label: 'Baris Sebelumnya',
      handler: () => {
        if (!detailModalOpen.value && draftItems.value.length > 0) {
          selectedDraftIndex.value = Math.max(selectedDraftIndex.value - 1, 0)
        }
      },
    },
    {
      key: 'ArrowDown',
      label: 'Baris Berikutnya',
      handler: () => {
        if (!detailModalOpen.value && draftItems.value.length > 0) {
          selectedDraftIndex.value = Math.min(
            selectedDraftIndex.value + 1,
            draftItems.value.length - 1
          )
        }
      },
    },
    {
      key: 'Delete',
      label: 'Hapus Baris',
      handler: () => {
        if (!detailModalOpen.value && selectedDraftIndex.value >= 0) {
          removeDraftItem(selectedDraftIndex.value)
        }
      },
    },
    {
      key: 'Escape',
      label: 'Batal',
      handler: () => {
        if (!detailModalOpen.value) {
          searchResults.value = []
          productSearchInput.value?.focus()
        }
      },
    },
  ],
  [
    {
      keys: 'F6',
      label: 'Supplier/Tgl/Catatan',
      action: () => {
        supplierInput.value?.focus()
        supplierInput.value?.select()
      },
    },
    { keys: 'F4', label: 'Cari Produk', action: () => productSearchInput.value?.focus() },
    { keys: '↑ / ↓', label: 'Pilih Baris' },
    {
      keys: 'F3',
      label: 'Edit Satuan/Qty/Harga',
      action: () => {
        if (draftItems.value.length > 0) {
          focusDraftRow(selectedDraftIndex.value >= 0 ? selectedDraftIndex.value : 0)
        }
      },
    },
    { keys: 'Enter', label: 'Lanjut / Tambah' },
    { keys: 'F2', label: 'Simpan Nota', action: () => savePurchase() },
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

    <div class="space-y-4 rounded-lg border border-slate-200 bg-white p-5 shadow-sm">
      <div class="grid grid-cols-1 gap-3 sm:grid-cols-3">
        <div class="relative">
          <label for="nota-supplier" class="block text-xs font-medium text-slate-700">
            Supplier (Opsional — F6)
          </label>
          <input
            id="nota-supplier"
            ref="supplierInput"
            v-model="supplierQuery"
            type="text"
            autocomplete="off"
            placeholder="Ketik untuk cari supplier..."
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
            @focus="openSupplierDropdown"
            @input="openSupplierDropdown"
            @blur="handleSupplierBlur"
            @keydown="handleSupplierKeyDown"
          />

          <ul
            v-if="supplierDropdownOpen"
            class="absolute z-20 mt-1 max-h-52 w-full overflow-auto rounded-md border border-slate-200 bg-white shadow-lg"
          >
            <li
              v-for="(opt, idx) in filteredSupplierOptions"
              :key="opt.id || 'none'"
              :ref="(el) => setSupplierOptionRef(el, idx)"
              class="cursor-pointer px-3 py-2 text-sm"
              :class="
                idx === supplierSelectedIndex
                  ? 'bg-teal-50 font-semibold text-teal-900'
                  : 'text-slate-700 hover:bg-slate-50'
              "
              @mousedown.prevent="chooseSupplierOption(opt)"
            >
              {{ opt.name }}
            </li>
          </ul>
        </div>

        <div>
          <label for="nota-tanggal" class="block text-xs font-medium text-slate-700">
            Tanggal Nota
          </label>
          <input
            id="nota-tanggal"
            ref="dateInput"
            v-model="purchaseDate"
            type="date"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="noteInput?.focus()"
          />
        </div>

        <div>
          <label for="nota-catatan" class="block text-xs font-medium text-slate-700">
            Catatan
          </label>
          <input
            id="nota-catatan"
            ref="noteInput"
            v-model="note"
            type="text"
            placeholder="Contoh: Nota kulakan pagi"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="productSearchInput?.focus()"
          />
        </div>
      </div>

      <div class="relative">
        <label for="cari-produk-masuk" class="block text-xs font-medium text-slate-700">
          Tambah Barang (Scan Barcode, Ketik Nama, atau +10 lalu Enter — F4)
        </label>
        <div class="mt-1 flex items-stretch gap-2">
          <div class="w-24 shrink-0">
            <label for="masuk-qty-awal" class="sr-only">Qty scan berikutnya</label>
            <div class="flex h-full items-center rounded-md border border-slate-300 bg-white px-2.5">
              <span class="text-xs font-semibold text-slate-500">Qty</span>
              <input
                id="masuk-qty-awal"
                v-model.number="pendingQty"
                type="number"
                min="0.01"
                step="any"
                class="w-full bg-transparent text-right text-sm font-bold text-slate-900 focus:outline-none"
                @keydown.enter.prevent="productSearchInput?.focus()"
              />
            </div>
          </div>

          <div class="relative flex-1">
            <input
              id="cari-produk-masuk"
              ref="productSearchInput"
              v-model="productQuery"
              type="text"
              placeholder="Ketik nama, scan barcode, atau +10 lalu Enter..."
              class="w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
              @keydown="handleSearchKeyDown"
            />
            <span
              v-if="pendingQty !== 1"
              class="absolute right-3 top-1/2 -translate-y-1/2 rounded-full bg-amber-100 px-2.5 py-0.5 text-xs font-bold text-amber-800"
            >
              Scan berikutnya: {{ pendingQty }}x
            </span>
          </div>
        </div>

        <ul
          v-if="searchResults.length > 0"
          class="absolute z-20 mt-1 max-h-60 w-full overflow-auto rounded-md border border-slate-200 bg-white shadow-lg"
        >
          <li
            v-for="(prod, idx) in searchResults"
            :key="prod.id"
            :ref="(el) => setSearchResultRef(el, idx)"
            class="flex cursor-pointer items-center justify-between px-3 py-2 text-sm"
            :class="idx === searchSelectedIndex ? 'bg-teal-50 text-teal-900' : 'hover:bg-slate-50'"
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
            <tr
              v-for="(item, idx) in draftItems"
              :key="item.productId"
              :ref="(el) => setDraftRowRef(el, idx)"
              :class="
                idx === selectedDraftIndex
                  ? 'bg-teal-50 ring-1 ring-inset ring-teal-500'
                  : 'hover:bg-slate-50'
              "
              @click="selectedDraftIndex = idx"
            >
              <td class="px-3 py-2">
                <div class="font-medium text-slate-900">{{ item.name }}</div>
                <div class="font-mono text-xs text-slate-500">{{ item.code }}</div>
              </td>
              <td class="px-3 py-2">
                <select
                  :ref="(el) => setUnitRef(el, idx)"
                  v-model="item.selectedUnitLabel"
                  class="w-full rounded border border-slate-300 bg-white px-2 py-1 text-xs"
                  @focus="selectedDraftIndex = idx"
                  @change="handleUnitChange(item)"
                  @keydown.enter.prevent="qtyRefs[idx]?.focus(); qtyRefs[idx]?.select()"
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
                  @focus="selectedDraftIndex = idx"
                  @keydown.enter.prevent="priceRefs[idx]?.focus(); priceRefs[idx]?.select()"
                />
              </td>
              <td class="px-3 py-2">
                <input
                  :ref="(el) => setPriceRef(el, idx)"
                  v-model.number="item.buyPrice"
                  type="number"
                  min="0"
                  step="1"
                  class="w-full rounded border border-slate-300 px-2 py-1 text-right text-sm"
                  @focus="selectedDraftIndex = idx"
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
            class="rounded-md bg-teal-600 px-5 py-2 text-sm font-semibold text-white hover:bg-teal-700 disabled:cursor-not-allowed disabled:opacity-50"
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

