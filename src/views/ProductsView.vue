<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref, watch } from 'vue'
import { useRoute } from 'vue-router'
import BaseModal from '@/components/BaseModal.vue'
import DataTable, { type TableColumn } from '@/components/DataTable.vue'
import ImportProductsModal from '@/components/ImportProductsModal.vue'
import MobileProductsPanel from '@/components/mobile/MobileProductsPanel.vue'
import { useDevice } from '@/composables/useDevice'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useToast } from '@/composables/useToast'
import { supabase } from '@/lib/supabase'
import type { Category } from '@/types/category'
import type { Product, ProductType } from '@/types/product'
import type { ProductUnit, Unit } from '@/types/unit'
import { resizeImageToDataUrl } from '@/utils/imageResize'

const PAGE_SIZE = 15
const route = useRoute()

const pageProductType = computed<ProductType>(() => {
  const t = route.meta?.productType
  if (t === 'service' || t === 'normal') return t
  return 'retail'
})

const pageTitle = computed(() => {
  if (pageProductType.value === 'service') return 'Produk Service (Jasa)'
  if (pageProductType.value === 'normal') return 'Produk Normal (Tanpa Stok)'
  return 'Produk Retail (Stok)'
})

const pageSubtitle = computed(() => {
  if (pageProductType.value === 'service') {
    return 'Kelola daftar layanan/jasa. Penjualan jasa tidak mengurangi stok.'
  }
  if (pageProductType.value === 'normal') {
    return 'Kelola produk/menu tanpa pelacakan stok (cocok untuk coffee shop, kue, makanan).'
  }
  return 'Kelola master barang retail. Stok berubah otomatis lewat barang masuk, penjualan, dan penyesuaian stok.'
})

const columns: TableColumn[] = [
  { key: 'code', label: 'Kode / Barcode', width: 'w-36' },
  { key: 'name', label: 'Nama Produk' },
  { key: 'category', label: 'Kategori', width: 'w-36' },
  { key: 'unit', label: 'Satuan', width: 'w-20', align: 'center' },
  { key: 'buy_price', label: 'Harga Beli', width: 'w-28', align: 'right' },
  { key: 'sell_price', label: 'Harga Jual', width: 'w-28', align: 'right' },
  { key: 'stock', label: 'Stok', width: 'w-20', align: 'right' },
  { key: 'is_active', label: 'Status', width: 'w-24', align: 'center' },
]

const products = ref<Product[]>([])
const categories = ref<Category[]>([])
const units = ref<Unit[]>([])
const totalCount = ref(0)
const currentPage = ref(1)
const loading = ref(false)
const pageError = ref('')
const { isMobile } = useDevice()
const { showToast } = useToast()

watch(pageError, (msg) => {
  if (msg) {
    showToast(msg, 'error')
    pageError.value = ''
  }
})

const searchQuery = ref('')
const selectedCategoryId = ref('')
const showInactive = ref(false)
const selectedIndex = ref(0)
const searchInput = ref<HTMLInputElement | null>(null)

// Modal tambah / edit
const formModalOpen = ref(false)
const editingProduct = ref<Product | null>(null)
const formCode = ref('')
const formName = ref('')
const formCategoryId = ref('')
const formUnit = ref('pcs')
const formBuyPrice = ref(0)
const formSellPrice = ref(0)
const formMinStock = ref(0)
const formProductType = ref<ProductType>('retail')
const formIsFavorite = ref(false)
const formImageUrl = ref('')
const formConversions = ref<ProductUnit[]>([])
const formError = ref('')
const saving = ref(false)

// Refs input modal untuk navigasi Enter
const nameInput = ref<HTMLInputElement | null>(null)
const categorySelect = ref<HTMLSelectElement | null>(null)
const unitSelect = ref<HTMLSelectElement | null>(null)
const buyPriceInput = ref<HTMLInputElement | null>(null)
const sellPriceInput = ref<HTMLInputElement | null>(null)
const minStockInput = ref<HTMLInputElement | null>(null)

// Modal konfirmasi nonaktifkan / aktifkan
const confirmModalOpen = ref(false)
const targetProduct = ref<Product | null>(null)
const confirmError = ref('')
const updatingStatus = ref(false)
const importModalOpen = ref(false)

let searchDebounceTimer: ReturnType<typeof setTimeout> | null = null
let pendingSearchFlush = false

const isAnyModalOpen = computed(
  () => formModalOpen.value || confirmModalOpen.value || importModalOpen.value
)
const totalPages = computed(() => Math.max(1, Math.ceil(totalCount.value / PAGE_SIZE)))

const selectedProduct = computed<Product | null>(() => {
  if (selectedIndex.value < 0 || selectedIndex.value >= products.value.length) {
    return null
  }
  return products.value[selectedIndex.value]
})

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(value)
}

async function fetchCategories() {
  const { data } = await supabase
    .from('categories')
    .select('id, name, is_active, created_at')
    .eq('is_active', true)
    .order('name', { ascending: true })

  categories.value = data ?? []
}

async function fetchUnits() {
  const { data } = await supabase
    .from('units')
    .select('id, name, default_conversion, is_active, created_at')
    .eq('is_active', true)
    .order('name', { ascending: true })

  units.value = (data ?? []).map((u) => ({
    ...u,
    default_conversion: Number(u.default_conversion),
  }))
}

async function fetchProducts() {
  loading.value = true
  pageError.value = ''
  pendingSearchFlush = false

  const from = (currentPage.value - 1) * PAGE_SIZE
  const to = from + PAGE_SIZE - 1

  try {
    let query = supabase
      .from('products')
      .select(
        'id, code, name, category_id, unit, buy_price, sell_price, stock, min_stock, product_type, is_service, is_favorite, image_url, is_active, created_at, categories(name), product_units(id, product_id, unit_id, conversion_qty, sell_price, units(name))',
        { count: 'exact' }
      )
      .eq('product_type', pageProductType.value)
      .order('name', { ascending: true })
      .range(from, to)

    if (!showInactive.value) {
      query = query.eq('is_active', true)
    }

    if (selectedCategoryId.value) {
      query = query.eq('category_id', selectedCategoryId.value)
    }

    const safeKeyword = searchQuery.value.replace(/[(),]/g, ' ').trim()
    if (safeKeyword) {
      query = query.or(`name.ilike.%${safeKeyword}%,code.ilike.%${safeKeyword}%`)
    }

    const { data, count, error } = await query

    if (error) {
      pageError.value = 'Gagal memuat data produk.'
      return
    }

    products.value = (data ?? []).map((row) => ({
      ...row,
      buy_price: Number(row.buy_price),
      sell_price: Number(row.sell_price),
      stock: Number(row.stock),
      min_stock: Number(row.min_stock),
      categories: Array.isArray(row.categories) ? row.categories[0] ?? null : row.categories,
      product_units: (row.product_units ?? []).map((pu) => ({
        ...pu,
        conversion_qty: Number(pu.conversion_qty),
        sell_price: pu.sell_price === null ? null : Number(pu.sell_price),
        units: Array.isArray(pu.units) ? pu.units[0] ?? null : pu.units,
      })),
    }))
    totalCount.value = count ?? 0

    if (products.value.length === 0) {
      selectedIndex.value = -1
    } else if (selectedIndex.value < 0 || selectedIndex.value >= products.value.length) {
      selectedIndex.value = 0
    }
  } catch {
    pageError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    loading.value = false
  }
}

watch(searchQuery, () => {
  if (searchDebounceTimer) clearTimeout(searchDebounceTimer)
  pendingSearchFlush = true
  searchDebounceTimer = setTimeout(() => {
    currentPage.value = 1
    selectedIndex.value = 0
    fetchProducts()
  }, 250)
})

watch([selectedCategoryId, showInactive], () => {
  currentPage.value = 1
  selectedIndex.value = 0
  fetchProducts()
})

function goToPage(page: number) {
  if (page < 1 || page > totalPages.value || page === currentPage.value) return
  currentPage.value = page
  selectedIndex.value = 0
  fetchProducts()
}

function moveSelection(delta: number) {
  const count = products.value.length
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

function openCreateModal() {
  editingProduct.value = null
  formCode.value = ''
  formName.value = ''
  formCategoryId.value = selectedCategoryId.value || ''
  formUnit.value = 'pcs'
  formBuyPrice.value = 0
  formSellPrice.value = 0
  formMinStock.value = 0
  formProductType.value = pageProductType.value
  formIsFavorite.value = false
  formImageUrl.value = ''
  formConversions.value = []
  formError.value = ''
  formModalOpen.value = true
}

function openEditModal(product: Product) {
  editingProduct.value = product
  formCode.value = product.code
  formName.value = product.name
  formCategoryId.value = product.category_id ?? ''
  formUnit.value = product.unit
  formBuyPrice.value = product.buy_price
  formSellPrice.value = product.sell_price
  formMinStock.value = product.min_stock
  formProductType.value =
    product.product_type === 'service' || product.product_type === 'normal'
      ? product.product_type
      : product.is_service
        ? 'service'
        : 'retail'
  formIsFavorite.value = Boolean(product.is_favorite)
  formImageUrl.value = product.image_url ?? ''
  formConversions.value = (product.product_units ?? []).map((pu) => ({
    unit_id: pu.unit_id,
    conversion_qty: pu.conversion_qty,
    sell_price: pu.sell_price,
  }))
  formError.value = ''
  formModalOpen.value = true
}

function removeProductImage() {
  formImageUrl.value = ''
}

async function handleProductImageChange(event: Event) {
  const input = event.target as HTMLInputElement
  const file = input.files?.[0]
  if (!file) return

  if (!file.type.startsWith('image/')) {
    formError.value = 'File foto harus berupa gambar (PNG/JPG/WebP).'
    return
  }

  try {
    formError.value = ''
    formImageUrl.value = await resizeImageToDataUrl(file, 160, 'image/jpeg', 0.82)
  } catch (err) {
    formError.value = err instanceof Error ? err.message : 'Gagal memproses foto produk.'
  } finally {
    input.value = ''
  }
}

function addConversionRow() {
  const defaultUnit = units.value.find(
    (u) =>
      u.name.toLowerCase() !== formUnit.value.trim().toLowerCase() &&
      !formConversions.value.some((c) => c.unit_id === u.id)
  )
  formConversions.value.push({
    unit_id: defaultUnit?.id ?? '',
    conversion_qty: defaultUnit?.default_conversion ?? 1,
    sell_price: null,
  })
}

function removeConversionRow(index: number) {
  formConversions.value.splice(index, 1)
}

function handleConversionUnitChange(index: number) {
  const row = formConversions.value[index]
  if (!row) return
  const matched = units.value.find((u) => u.id === row.unit_id)
  if (matched) {
    row.conversion_qty = matched.default_conversion
  }
}

function openConfirmModal(product: Product) {
  targetProduct.value = product
  confirmError.value = ''
  confirmModalOpen.value = true
}

async function saveProduct() {
  if (saving.value) return

  const rawCode = formCode.value.trim()
  const trimmedName = formName.value.trim()
  const trimmedUnit = formUnit.value.trim()
  const buyPrice = Number(formBuyPrice.value)
  const sellPrice = Number(formSellPrice.value)
  const minStock = Number(formMinStock.value)

  if (formProductType.value === 'retail' && !rawCode) {
    formError.value = 'Kode / barcode wajib diisi untuk produk retail.'
    return
  }
  const codePrefix = formProductType.value === 'service' ? 'SVC' : 'NRM'
  const trimmedCode =
    rawCode || `${codePrefix}-${crypto.randomUUID().slice(0, 8).toUpperCase()}`
  if (!trimmedName) {
    formError.value = 'Nama produk wajib diisi.'
    return
  }
  if (!trimmedUnit) {
    formError.value = 'Satuan wajib diisi.'
    return
  }
  if (Number.isNaN(buyPrice) || buyPrice < 0) {
    formError.value = 'Harga beli tidak boleh negatif.'
    return
  }
  if (Number.isNaN(sellPrice) || sellPrice < 0) {
    formError.value = 'Harga jual tidak boleh negatif.'
    return
  }
  if (Number.isNaN(minStock) || minStock < 0) {
    formError.value = 'Stok minimal tidak boleh negatif.'
    return
  }

  const seenUnitIds = new Set<string>()
  for (const conv of formConversions.value) {
    if (!conv.unit_id) {
      formError.value = 'Pilih satuan pada semua baris konversi.'
      return
    }
    if (seenUnitIds.has(conv.unit_id)) {
      formError.value = 'Satuan konversi tidak boleh duplikat.'
      return
    }
    seenUnitIds.add(conv.unit_id)
    if (Number.isNaN(Number(conv.conversion_qty)) || Number(conv.conversion_qty) <= 0) {
      formError.value = 'Isi konversi harus lebih dari 0.'
      return
    }
    if (
      conv.sell_price !== null &&
      conv.sell_price !== undefined &&
      String(conv.sell_price) !== '' &&
      Number(conv.sell_price) < 0
    ) {
      formError.value = 'Harga jual konversi tidak boleh negatif.'
      return
    }
  }

  saving.value = true
  formError.value = ''

  const payload = {
    code: trimmedCode,
    name: trimmedName,
    category_id: formCategoryId.value || null,
    unit: trimmedUnit,
    buy_price: buyPrice,
    sell_price: sellPrice,
    min_stock: minStock,
    product_type: formProductType.value,
    is_service: formProductType.value === 'service',
    is_favorite: formIsFavorite.value,
    image_url: formImageUrl.value.trim() || null,
  }

  try {
    let productId = editingProduct.value?.id ?? ''

    if (editingProduct.value) {
      const { error } = await supabase
        .from('products')
        .update(payload)
        .eq('id', editingProduct.value.id)

      if (error) {
        formError.value =
          error.code === '23505'
            ? 'Kode / barcode sudah digunakan produk lain.'
            : 'Gagal menyimpan perubahan produk.'
        return
      }
    } else {
      const { data: inserted, error } = await supabase
        .from('products')
        .insert(payload)
        .select('id')
        .single()

      if (error || !inserted) {
        formError.value =
          error?.code === '23505'
            ? 'Kode / barcode sudah digunakan produk lain.'
            : 'Gagal menambah produk.'
        return
      }
      productId = inserted.id
    }

    const { error: deleteErr } = await supabase
      .from('product_units')
      .delete()
      .eq('product_id', productId)

    if (deleteErr) {
      formError.value = 'Produk tersimpan, tetapi gagal memperbarui konversi satuan.'
      return
    }

    if (formConversions.value.length > 0) {
      const conversionPayload = formConversions.value.map((conv) => ({
        product_id: productId,
        unit_id: conv.unit_id,
        conversion_qty: Number(conv.conversion_qty),
        sell_price:
          conv.sell_price === null || conv.sell_price === undefined || String(conv.sell_price) === ''
            ? null
            : Number(conv.sell_price),
      }))
      const { error: insertConvErr } = await supabase
        .from('product_units')
        .insert(conversionPayload)

      if (insertConvErr) {
        formError.value = 'Produk tersimpan, tetapi gagal menyimpan konversi satuan.'
        return
      }
    }

    formModalOpen.value = false
    await fetchProducts()
  } catch {
    formError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    saving.value = false
  }
}

async function toggleProductStatus() {
  if (!targetProduct.value || updatingStatus.value) return
  updatingStatus.value = true
  confirmError.value = ''

  const nextActive = !targetProduct.value.is_active
  try {
    const { error } = await supabase
      .from('products')
      .update({ is_active: nextActive })
      .eq('id', targetProduct.value.id)

    if (error) {
      confirmError.value = 'Gagal mengubah status produk.'
      return
    }

    confirmModalOpen.value = false
    await fetchProducts()
  } catch {
    confirmError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    updatingStatus.value = false
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'F2',
      label: 'Tambah',
      handler: () => {
        if (!isAnyModalOpen.value) openCreateModal()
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
      label: 'Cari / Edit',
      allowInInput: true,
      handler: () => {
        if (isAnyModalOpen.value) return
        if (pendingSearchFlush) {
          if (searchDebounceTimer) clearTimeout(searchDebounceTimer)
          currentPage.value = 1
          selectedIndex.value = 0
          fetchProducts()
          return
        }
        if (selectedProduct.value) {
          openEditModal(selectedProduct.value)
        }
      },
    },
    {
      key: 'Delete',
      label: 'Nonaktifkan',
      handler: () => {
        if (!isAnyModalOpen.value && selectedProduct.value) {
          openConfirmModal(selectedProduct.value)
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
    { keys: 'F2', label: 'Tambah' },
    { keys: 'F4', label: 'Cari' },
    { keys: '↑ / ↓', label: 'Pilih Baris' },
    { keys: 'Enter', label: 'Edit / Simpan' },
    { keys: 'Del', label: 'Nonaktifkan' },
    { keys: 'PgUp/Dn', label: 'Halaman' },
    { keys: 'Esc', label: 'Batal / Tutup' },
  ]
)

function handleImported() {
  fetchCategories()
  fetchProducts()
}

watch(
  () => route.path,
  () => {
    currentPage.value = 1
    fetchProducts()
  }
)

onMounted(async () => {
  searchInput.value?.focus()
  await Promise.all([fetchCategories(), fetchUnits(), fetchProducts()])
})

onUnmounted(() => {
  if (searchDebounceTimer) clearTimeout(searchDebounceTimer)
})
</script>

<template>
  <MobileProductsPanel v-if="isMobile" />
  <section v-else class="space-y-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">{{ pageTitle }}</h2>
        <p class="text-xs text-slate-600">
          {{ pageSubtitle }}
        </p>
      </div>

      <div class="flex items-center gap-2">
        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-semibold text-slate-700 hover:bg-slate-100"
          @click="importModalOpen = true"
        >
          Impor CSV
        </button>
        <button
          type="button"
          class="rounded-md bg-teal-600 px-4 py-2 text-sm font-semibold text-white hover:bg-teal-700"
          @click="openCreateModal"
        >
          + Tambah Produk (F2)
        </button>
      </div>
    </div>

    <div class="flex flex-wrap items-center justify-between gap-3">
      <div class="flex flex-1 flex-wrap items-center gap-3">
        <div class="w-full max-w-xs">
          <label for="cari-produk" class="sr-only">Cari nama atau barcode produk</label>
          <input
            id="cari-produk"
            ref="searchInput"
            v-model="searchQuery"
            type="text"
            placeholder="Scan barcode atau ketik nama... (F4)"
            class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div class="w-48">
          <label for="filter-kategori" class="sr-only">Filter kategori</label>
          <select
            id="filter-kategori"
            v-model="selectedCategoryId"
            class="w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
          >
            <option value="">Semua Kategori</option>
            <option v-for="cat in categories" :key="cat.id" :value="cat.id">
              {{ cat.name }}
            </option>
          </select>
        </div>
      </div>

      <label class="inline-flex cursor-pointer items-center gap-2 text-sm text-slate-700">
        <input
          v-model="showInactive"
          type="checkbox"
          class="h-4 w-4 rounded border-slate-300 text-teal-600"
        />
        Tampilkan produk nonaktif
      </label>
    </div>

    <DataTable
      v-model:selected-index="selectedIndex"
      :columns="columns"
      :rows="products"
      :loading="loading"
      empty-message="Tidak ada produk yang cocok."
      @row-activate="(row) => openEditModal(row)"
    >
      <template #cell-code="{ row }">
        <span class="font-mono text-xs text-slate-700">{{ row.code }}</span>
      </template>

      <template #cell-category="{ row }">
        <span class="text-slate-600">{{ row.categories?.name ?? '-' }}</span>
      </template>

      <template #cell-unit="{ row }">
        <div>
          <span>{{ row.unit }}</span>
          <div
            v-if="row.product_units && row.product_units.length > 0"
            class="mt-0.5 text-[11px] text-slate-500"
          >
            {{
              row.product_units
                .map((pu) => `1 ${pu.units?.name ?? 'satuan'}=${pu.conversion_qty}`)
                .join(', ')
            }}
          </div>
        </div>
      </template>

      <template #cell-buy_price="{ row }">
        {{ formatCurrency(row.buy_price) }}
      </template>

      <template #cell-sell_price="{ row }">
        <span class="font-medium text-slate-900">{{ formatCurrency(row.sell_price) }}</span>
      </template>

      <template #cell-stock="{ row }">
        <span
          class="font-semibold"
          :class="row.stock <= row.min_stock ? 'text-red-600' : 'text-slate-800'"
        >
          {{ row.stock }}
        </span>
      </template>

      <template #cell-is_active="{ row }">
        <span
          class="inline-flex rounded-full px-2 py-0.5 text-xs font-medium"
          :class="
            row.is_active ? 'bg-emerald-100 text-emerald-800' : 'bg-slate-200 text-slate-700'
          "
        >
          {{ row.is_active ? 'Aktif' : 'Nonaktif' }}
        </span>
      </template>

      <template #actions="{ row }">
        <div class="inline-flex items-center gap-2">
          <button
            type="button"
            class="rounded border border-slate-300 bg-white px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click.stop="openEditModal(row)"
          >
            Edit
          </button>
          <button
            type="button"
            class="rounded border px-2.5 py-1 text-xs font-medium"
            :class="
              row.is_active
                ? 'border-red-200 bg-red-50 text-red-700 hover:bg-red-100'
                : 'border-emerald-200 bg-emerald-50 text-emerald-700 hover:bg-emerald-100'
            "
            @click.stop="openConfirmModal(row)"
          >
            {{ row.is_active ? 'Nonaktifkan' : 'Aktifkan' }}
          </button>
        </div>
      </template>
    </DataTable>

    <div class="flex flex-wrap items-center justify-between gap-3 text-sm text-slate-600">
      <div>
        Halaman <strong class="text-slate-900">{{ currentPage }}</strong> dari
        <strong class="text-slate-900">{{ totalPages }}</strong> (Total
        <strong class="text-slate-900">{{ totalCount }}</strong> produk)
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

    <BaseModal
      v-model="formModalOpen"
      :title="editingProduct ? 'Edit Produk' : 'Tambah Produk'"
      max-width="max-w-lg"
    >
      <form class="space-y-3" @submit.prevent="saveProduct">
        <div
          v-if="formError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ formError }}
        </div>

        <div class="grid grid-cols-1 gap-3 sm:grid-cols-2">
          <div>
            <label for="produk-kode" class="block text-sm font-medium text-slate-700">
              Kode / Barcode
              <span v-if="formProductType !== 'retail'" class="text-xs font-normal text-slate-500">
                (Opsional)
              </span>
            </label>
            <input
              id="produk-kode"
              v-model="formCode"
              data-autofocus
              type="text"
              :placeholder="
                formProductType === 'retail'
                  ? 'Scan atau ketik kode'
                  : 'Opsional (otomatis jika kosong)'
              "
              class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 font-mono text-sm text-slate-900"
              @keydown.enter.prevent="nameInput?.focus()"
            />
          </div>

          <div>
            <label for="produk-satuan" class="block text-sm font-medium text-slate-700">
              Satuan Dasar
            </label>
            <select
              id="produk-satuan"
              ref="unitSelect"
              v-model="formUnit"
              class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
              @keydown.enter.prevent="buyPriceInput?.focus()"
            >
              <option v-if="units.length === 0" value="pcs">pcs</option>
              <option v-for="u in units" :key="u.id" :value="u.name">
                {{ u.name }}
              </option>
            </select>
          </div>
        </div>

        <div>
          <label for="produk-nama" class="block text-sm font-medium text-slate-700">
            Nama Produk
          </label>
          <input
            id="produk-nama"
            ref="nameInput"
            v-model="formName"
            type="text"
            placeholder="Contoh: Indomie Goreng"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="categorySelect?.focus()"
          />
        </div>

        <div>
          <label for="produk-kategori" class="block text-sm font-medium text-slate-700">
            Kategori
          </label>
          <select
            id="produk-kategori"
            ref="categorySelect"
            v-model="formCategoryId"
            class="mt-1 w-full rounded-md border border-slate-300 bg-white px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="unitSelect?.focus()"
          >
            <option value="">-- Tanpa Kategori --</option>
            <option v-for="cat in categories" :key="cat.id" :value="cat.id">
              {{ cat.name }}
            </option>
          </select>
        </div>

        <div class="grid grid-cols-1 gap-3 sm:grid-cols-3">
          <div>
            <label for="produk-harga-beli" class="block text-sm font-medium text-slate-700">
              Harga Beli
            </label>
            <input
              id="produk-harga-beli"
              ref="buyPriceInput"
              v-model.number="formBuyPrice"
              type="number"
              min="0"
              step="1"
              class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
              @keydown.enter.prevent="sellPriceInput?.focus()"
            />
            <div class="mt-1 text-[11px] font-semibold text-teal-700">
              {{ formatCurrency(Number(formBuyPrice) || 0) }}
            </div>
          </div>

          <div>
            <label for="produk-harga-jual" class="block text-sm font-medium text-slate-700">
              Harga Jual
            </label>
            <input
              id="produk-harga-jual"
              ref="sellPriceInput"
              v-model.number="formSellPrice"
              type="number"
              min="0"
              step="1"
              class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
              @keydown.enter.prevent="minStockInput?.focus()"
            />
            <div class="mt-1 text-[11px] font-semibold text-teal-700">
              {{ formatCurrency(Number(formSellPrice) || 0) }}
            </div>
          </div>

          <div>
            <label for="produk-stok-min" class="block text-sm font-medium text-slate-700">
              Stok Minimal
            </label>
            <input
              id="produk-stok-min"
              ref="minStockInput"
              v-model.number="formMinStock"
              type="number"
              min="0"
              step="1"
              class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
              @keydown.enter.prevent="saveProduct"
            />
          </div>
        </div>

        <div class="grid grid-cols-1 gap-3 rounded-md border border-slate-200 bg-slate-50 p-3 sm:grid-cols-2">
          <label class="flex cursor-pointer items-center gap-2 text-xs font-medium text-slate-800 sm:col-span-2">
            <input
              v-model="formIsFavorite"
              type="checkbox"
              class="h-4 w-4 rounded border-slate-300 text-teal-600"
            />
            <span>Tandai sebagai Favorit (Kasir Cepat)</span>
          </label>
          <div class="sm:col-span-2">
            <span class="block text-xs font-medium text-slate-700">
              Foto Produk (Opsional)
            </span>
            <div class="mt-1.5 flex items-center gap-3">
              <div
                class="flex h-12 w-12 shrink-0 items-center justify-center overflow-hidden rounded-lg border border-slate-200 bg-white"
              >
                <img
                  v-if="formImageUrl"
                  :src="formImageUrl"
                  alt="Foto produk"
                  class="h-full w-full object-cover"
                />
                <span v-else class="text-[10px] text-slate-400">Inisial</span>
              </div>
              <div class="flex flex-1 flex-wrap items-center gap-2">
                <input
                  id="produk-image-file"
                  type="file"
                  accept="image/*"
                  class="block max-w-full text-xs text-slate-700 file:mr-2 file:rounded-md file:border file:border-slate-300 file:bg-white file:px-3 file:py-1.5 file:text-xs file:font-semibold file:text-slate-700 hover:file:bg-slate-100"
                  @change="handleProductImageChange"
                />
                <button
                  v-if="formImageUrl"
                  type="button"
                  class="rounded border border-red-200 bg-red-50 px-2.5 py-1 text-xs font-medium text-red-700 hover:bg-red-100"
                  @click="removeProductImage"
                >
                  Hapus Foto
                </button>
              </div>
            </div>
          </div>
        </div>

        <div class="rounded-md border border-slate-200 bg-slate-50 p-3">
          <div class="flex items-center justify-between">
            <span class="text-xs font-semibold text-slate-700">
              Konversi Satuan (Opsional)
            </span>
            <button
              type="button"
              class="rounded border border-slate-300 bg-white px-2 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
              @click="addConversionRow"
            >
              + Tambah Konversi
            </button>
          </div>

          <p v-if="formConversions.length === 0" class="mt-1.5 text-xs text-slate-500">
            Contoh: 1 lusin = 12 {{ formUnit || 'pcs' }}, 1 dus = 24 atau 48 {{ formUnit || 'pcs' }}.
          </p>

          <div v-else class="mt-2 space-y-2">
            <div
              v-for="(conv, idx) in formConversions"
              :key="idx"
              class="grid grid-cols-12 items-center gap-2"
            >
              <div class="col-span-4">
                <select
                  v-model="conv.unit_id"
                  class="w-full rounded border border-slate-300 bg-white px-2 py-1.5 text-xs text-slate-900"
                  @change="handleConversionUnitChange(idx)"
                >
                  <option value="">Pilih satuan</option>
                  <option v-for="u in units" :key="u.id" :value="u.id">
                    {{ u.name }}
                  </option>
                </select>
              </div>
              <div class="col-span-3">
                <input
                  v-model.number="conv.conversion_qty"
                  type="number"
                  min="0.01"
                  step="any"
                  :placeholder="`Isi (${formUnit || 'pcs'})`"
                  class="w-full rounded border border-slate-300 bg-white px-2 py-1.5 text-xs text-slate-900"
                />
              </div>
              <div class="col-span-3">
                <input
                  v-model.number="conv.sell_price"
                  type="number"
                  min="0"
                  step="1"
                  placeholder="Harga (opsional)"
                  class="w-full rounded border border-slate-300 bg-white px-2 py-1.5 text-xs text-slate-900"
                />
                <div
                  v-if="Number(conv.sell_price) > 0"
                  class="mt-0.5 text-right text-[10px] font-semibold text-teal-700"
                >
                  {{ formatCurrency(Number(conv.sell_price)) }}
                </div>
              </div>
              <div class="col-span-2 text-right">
                <button
                  type="button"
                  class="rounded border border-red-200 bg-red-50 px-2 py-1 text-xs font-medium text-red-700 hover:bg-red-100"
                  @click="removeConversionRow(idx)"
                >
                  Hapus
                </button>
              </div>
            </div>
          </div>
        </div>

        <div class="rounded-md bg-slate-100 px-3 py-2 text-xs text-slate-600">
          Stok saat ini:
          <strong class="text-slate-900">{{ editingProduct ? editingProduct.stock : 0 }}</strong>
          (tidak dapat diedit langsung dari form produk).
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="formModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="saving"
            class="rounded-md bg-teal-600 px-4 py-2 text-sm font-semibold text-white hover:bg-teal-700 disabled:opacity-60"
          >
            {{ saving ? 'Menyimpan...' : 'Simpan (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>

    <BaseModal
      v-model="confirmModalOpen"
      :title="targetProduct?.is_active ? 'Nonaktifkan Produk' : 'Aktifkan Produk'"
    >
      <div class="space-y-4">
        <div
          v-if="confirmError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ confirmError }}
        </div>

        <p class="text-sm text-slate-700">
          Apakah Anda yakin ingin
          {{ targetProduct?.is_active ? 'menonaktifkan' : 'mengaktifkan kembali' }} produk
          <strong class="font-semibold text-slate-900">{{ targetProduct?.name }}</strong
          >?
        </p>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="confirmModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="button"
            data-autofocus
            :disabled="updatingStatus"
            class="rounded-md px-4 py-2 text-sm font-semibold text-white disabled:opacity-60"
            :class="
              targetProduct?.is_active
                ? 'bg-red-600 hover:bg-red-700'
                : 'bg-emerald-600 hover:bg-emerald-700'
            "
            @click="toggleProductStatus"
          >
            {{
              updatingStatus
                ? 'Memproses...'
                : targetProduct?.is_active
                  ? 'Ya, Nonaktifkan'
                  : 'Ya, Aktifkan'
            }}
          </button>
        </div>
      </div>
    </BaseModal>
    <ImportProductsModal v-model="importModalOpen" @imported="handleImported" />
  </section>
</template>

