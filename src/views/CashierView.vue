<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import Receipt58mmModal from '@/components/Receipt58mmModal.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { supabase } from '@/lib/supabase'
import type { Product } from '@/types/product'
import type { ReceiptData } from '@/types/sale'

interface CartUnitOption {
  unitId: string | null
  label: string
  factor: number
  unitPrice: number
}

interface CartItem {
  key: string
  productId: string
  code: string
  name: string
  baseUnit: string
  stock: number
  unitOptions: CartUnitOption[]
  selectedUnitId: string | null
  unitPrice: number
  qty: number
}

interface SaleSuccessInfo {
  number: string
  total: number
  paid: number
  change: number
  duplicate: boolean
}

const requestId = ref(crypto.randomUUID())
const cart = ref<CartItem[]>([])
const selectedCartIndex = ref(0)

const scanQuery = ref('')
const searchResults = ref<Product[]>([])
const searchSelectedIndex = ref(0)
const searching = ref(false)
const scanInput = ref<HTMLInputElement | null>(null)
const qtyRefs = ref<HTMLInputElement[]>([])
let searchTimer: ReturnType<typeof setTimeout> | null = null

const pageError = ref('')
const lastSaleSuccess = ref<SaleSuccessInfo | null>(null)
const lastSaleReceipt = ref<ReceiptData | null>(null)
const receiptModalOpen = ref(false)

// Modal pembayaran (F9)
const payModalOpen = ref(false)
const paidAmount = ref(0)
const payInput = ref<HTMLInputElement | null>(null)
const payError = ref('')
const paying = ref(false)

// Modal konfirmasi hapus item (Delete)
const deleteModalOpen = ref(false)
const deletingIndex = ref(-1)

const isAnyModalOpen = computed(
  () => payModalOpen.value || deleteModalOpen.value || receiptModalOpen.value
)

const totalBelanja = computed(() =>
  cart.value.reduce((sum, item) => sum + Number(item.qty || 0) * item.unitPrice, 0)
)

const changeAmount = computed(() => Number(paidAmount.value || 0) - totalBelanja.value)

const selectedCartItem = computed<CartItem | null>(() => {
  if (selectedCartIndex.value < 0 || selectedCartIndex.value >= cart.value.length) {
    return null
  }
  return cart.value[selectedCartIndex.value]
})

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

async function focusScanInput() {
  await nextTick()
  scanInput.value?.focus()
}

function mapProductRow(row: Record<string, unknown>): Product {
  const rawUnits = Array.isArray(row.product_units) ? row.product_units : []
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
    product_units: rawUnits.map((pu: Record<string, unknown>) => ({
      id: pu.id ? String(pu.id) : undefined,
      unit_id: String(pu.unit_id),
      conversion_qty: Number(pu.conversion_qty),
      sell_price: pu.sell_price === null ? null : Number(pu.sell_price),
      units: Array.isArray(pu.units)
        ? (pu.units[0] as { name: string } | undefined) ?? null
        : (pu.units as { name: string } | null),
    })),
  }
}

async function searchProducts(keyword: string): Promise<Product[]> {
  const safeKeyword = keyword.replace(/[(),]/g, ' ').trim()
  if (!safeKeyword) {
    searchResults.value = []
    searchSelectedIndex.value = 0
    return []
  }

  searching.value = true
  try {
    const { data, error } = await supabase
      .from('products')
      .select(
        'id, code, name, category_id, unit, buy_price, sell_price, stock, min_stock, is_active, created_at, product_units(id, unit_id, conversion_qty, sell_price, units(name))'
      )
      .eq('is_active', true)
      .or(`name.ilike.%${safeKeyword}%,code.ilike.%${safeKeyword}%`)
      .order('name', { ascending: true })
      .limit(8)

    if (error) {
      pageError.value = 'Gagal mencari produk. Periksa koneksi internet.'
      return []
    }

    const mapped = (data ?? []).map((r) => mapProductRow(r as Record<string, unknown>))
    searchResults.value = mapped
    searchSelectedIndex.value = 0
    return mapped
  } catch {
    pageError.value = 'Gagal terhubung ke server. Periksa koneksi internet.'
    return []
  } finally {
    searching.value = false
  }
}

watch(scanQuery, (val) => {
  if (searchTimer) clearTimeout(searchTimer)
  if (!val.trim()) {
    searchResults.value = []
    searchSelectedIndex.value = 0
    return
  }
  searchTimer = setTimeout(() => {
    searchProducts(val)
  }, 180)
})

async function addProductToCart(product: Product) {
  pageError.value = ''
  if (product.stock <= 0) {
    pageError.value = `Stok "${product.name}" kosong (0 ${product.unit}).`
    scanQuery.value = ''
    searchResults.value = []
    await focusScanInput()
    return
  }

  const existingIdx = cart.value.findIndex(
    (item) => item.productId === product.id && item.selectedUnitId === null
  )
  if (existingIdx >= 0) {
    cart.value[existingIdx].qty += 1
    selectedCartIndex.value = existingIdx
  } else {
    const unitOptions: CartUnitOption[] = [
      {
        unitId: null,
        label: product.unit,
        factor: 1,
        unitPrice: product.sell_price,
      },
    ]

    for (const pu of product.product_units ?? []) {
      const uName = pu.units?.name
      if (uName && uName.toLowerCase() !== product.unit.toLowerCase()) {
        unitOptions.push({
          unitId: pu.unit_id,
          label: `${uName} (${pu.conversion_qty} ${product.unit})`,
          factor: pu.conversion_qty,
          unitPrice:
            pu.sell_price !== null
              ? pu.sell_price
              : Number((product.sell_price * pu.conversion_qty).toFixed(2)),
        })
      }
    }

    cart.value.push({
      key: `${product.id}-${Date.now()}-${Math.random()}`,
      productId: product.id,
      code: product.code,
      name: product.name,
      baseUnit: product.unit,
      stock: product.stock,
      unitOptions,
      selectedUnitId: null,
      unitPrice: product.sell_price,
      qty: 1,
    })
    selectedCartIndex.value = cart.value.length - 1
  }

  scanQuery.value = ''
  searchResults.value = []
  await focusScanInput()
}

function handleCartUnitChange(item: CartItem) {
  const matched = item.unitOptions.find((o) => o.unitId === item.selectedUnitId)
  if (matched) {
    item.unitPrice = matched.unitPrice
  }
}

async function handleScanKeyDown(event: KeyboardEvent) {
  if (event.key === 'ArrowDown') {
    event.preventDefault()
    if (searchResults.value.length > 0) {
      searchSelectedIndex.value = Math.min(
        searchSelectedIndex.value + 1,
        searchResults.value.length - 1
      )
    } else if (cart.value.length > 0) {
      selectedCartIndex.value = Math.min(selectedCartIndex.value + 1, cart.value.length - 1)
    }
    return
  }

  if (event.key === 'ArrowUp') {
    event.preventDefault()
    if (searchResults.value.length > 0) {
      searchSelectedIndex.value = Math.max(searchSelectedIndex.value - 1, 0)
    } else if (cart.value.length > 0) {
      selectedCartIndex.value = Math.max(selectedCartIndex.value - 1, 0)
    }
    return
  }

  if (event.key === 'Enter') {
    event.preventDefault()
    const keyword = scanQuery.value.trim()
    if (!keyword) {
      if (cart.value.length > 0) {
        openPayModal()
      }
      return
    }

    if (searchTimer) {
      clearTimeout(searchTimer)
      searchTimer = null
    }

    // Jika hasil pencarian sudah ada dan exact match atau dipilih
    let results = searchResults.value
    if (results.length === 0) {
      results = await searchProducts(keyword)
    }

    const exactCodeMatch = results.find(
      (p) => p.code.trim().toLowerCase() === keyword.toLowerCase()
    )
    if (exactCodeMatch) {
      await addProductToCart(exactCodeMatch)
      return
    }

    const chosen = results[searchSelectedIndex.value]
    if (chosen) {
      await addProductToCart(chosen)
    } else {
      pageError.value = `Produk dengan kode/nama "${keyword}" tidak ditemukan.`
      scanInput.value?.select()
    }
  }
}

function requestDeleteCartItem(index: number) {
  if (index < 0 || index >= cart.value.length) return
  deletingIndex.value = index
  deleteModalOpen.value = true
}

async function confirmDeleteCartItem() {
  if (deletingIndex.value >= 0 && deletingIndex.value < cart.value.length) {
    cart.value.splice(deletingIndex.value, 1)
    if (cart.value.length === 0) {
      selectedCartIndex.value = -1
    } else if (selectedCartIndex.value >= cart.value.length) {
      selectedCartIndex.value = cart.value.length - 1
    }
  }
  deleteModalOpen.value = false
  await focusScanInput()
}

function openPayModal() {
  pageError.value = ''
  if (cart.value.length === 0) {
    pageError.value = 'Keranjang masih kosong. Scan atau cari produk terlebih dahulu.'
    focusScanInput()
    return
  }
  for (const item of cart.value) {
    if (Number.isNaN(Number(item.qty)) || Number(item.qty) <= 0) {
      pageError.value = `Jumlah untuk "${item.name}" harus lebih dari 0.`
      return
    }
  }
  paidAmount.value = totalBelanja.value
  payError.value = ''
  payModalOpen.value = true
  nextTick(() => {
    payInput.value?.focus()
    payInput.value?.select()
  })
}

async function submitPayment() {
  if (paying.value) return
  payError.value = ''

  const paid = Number(paidAmount.value)
  if (Number.isNaN(paid) || paid < totalBelanja.value) {
    payError.value = 'Uang dibayar kurang dari total belanja.'
    payInput.value?.focus()
    payInput.value?.select()
    return
  }

  paying.value = true
  try {
    const itemsPayload = cart.value.map((item) => ({
      product_id: item.productId,
      unit_id: item.selectedUnitId ?? '',
      qty: Number(item.qty),
    }))

    const { data, error } = await supabase.rpc('create_sale', {
      p_request_id: requestId.value,
      p_paid: paid,
      p_items: itemsPayload,
    })

    if (error) {
      // Jangan hapus keranjang jika gagal!
      payError.value = error.message || 'Gagal menyimpan transaksi. Keranjang tetap aman.'
      return
    }

    const res = data as {
      number?: string
      total?: number
      paid?: number
      change?: number
      duplicate?: boolean
    } | null

    lastSaleSuccess.value = {
      number: res?.number ?? '-',
      total: Number(res?.total ?? totalBelanja.value),
      paid: Number(res?.paid ?? paid),
      change: Number(res?.change ?? changeAmount.value),
      duplicate: Boolean(res?.duplicate),
    }

    lastSaleReceipt.value = {
      number: lastSaleSuccess.value.number,
      createdAt: new Date().toISOString(),
      status: 'completed',
      total: lastSaleSuccess.value.total,
      paid: lastSaleSuccess.value.paid,
      change: lastSaleSuccess.value.change,
      items: cart.value.map((item) => {
        const unitLabel =
          item.unitOptions.find((u) => u.unitId === item.selectedUnitId)?.label ?? item.baseUnit
        return {
          name: item.name,
          qty: Number(item.qty),
          unit: unitLabel,
          price: item.unitPrice,
          subtotal: Number((Number(item.qty) * item.unitPrice).toFixed(2)),
        }
      }),
    }

    // Reset keranjang dan buat requestId baru hanya jika sukses
    cart.value = []
    selectedCartIndex.value = -1
    requestId.value = crypto.randomUUID()
    payModalOpen.value = false
    await focusScanInput()
  } catch {
    // Putus internet -> keranjang jangan hilang
    payError.value =
      'Gagal terhubung ke server (koneksi terputus). Keranjang tidak dihapus, silakan coba lagi.'
  } finally {
    paying.value = false
  }
}

watch(payModalOpen, (open) => {
  if (!open) {
    focusScanInput()
  }
})

watch(deleteModalOpen, (open) => {
  if (!open) {
    focusScanInput()
  }
})

watch(receiptModalOpen, (open) => {
  if (!open) {
    focusScanInput()
  }
})

function focusQtySelected() {
  if (!isAnyModalOpen.value && selectedCartItem.value) {
    const input = qtyRefs.value[selectedCartIndex.value]
    input?.focus()
    input?.select()
  }
}

function moveCartSelection(delta: number) {
  if (isAnyModalOpen.value || cart.value.length === 0) return
  const next = selectedCartIndex.value + delta
  selectedCartIndex.value = Math.max(0, Math.min(next, cart.value.length - 1))
}

useKeyboardShortcuts(
  [
    {
      key: 'F4',
      label: 'Scan / Cari',
      handler: () => {
        if (!isAnyModalOpen.value) {
          focusScanInput()
          scanInput.value?.select()
        }
      },
    },
    {
      key: 'F3',
      label: 'Ubah Qty',
      handler: () => focusQtySelected(),
    },
    {
      key: 'F9',
      label: 'Bayar',
      handler: () => {
        if (!isAnyModalOpen.value) openPayModal()
      },
    },
    {
      key: 'ArrowUp',
      label: 'Baris Sebelumnya',
      handler: () => moveCartSelection(-1),
    },
    {
      key: 'ArrowDown',
      label: 'Baris Berikutnya',
      handler: () => moveCartSelection(1),
    },
    {
      key: 'Delete',
      label: 'Hapus Item',
      handler: () => {
        if (!isAnyModalOpen.value && selectedCartItem.value) {
          requestDeleteCartItem(selectedCartIndex.value)
        }
      },
    },
    {
      key: 'Escape',
      label: 'Batal',
      handler: () => {
        if (!isAnyModalOpen.value) {
          searchResults.value = []
          scanQuery.value = ''
          focusScanInput()
        }
      },
    },
  ],
  [
    {
      keys: 'F4',
      label: 'Scan / Cari',
      action: () => {
        focusScanInput()
        scanInput.value?.select()
      },
    },
    {
      keys: '↑ / ↓',
      label: 'Pilih Baris',
      action: () => moveCartSelection(1),
    },
    {
      keys: 'F3',
      label: 'Ubah Qty',
      action: () => focusQtySelected(),
    },
    {
      keys: 'Del',
      label: 'Hapus Item',
      action: () => {
        if (!isAnyModalOpen.value && selectedCartItem.value) {
          requestDeleteCartItem(selectedCartIndex.value)
        }
      },
    },
    {
      keys: 'Enter (kosong) / F9',
      label: 'Bayar',
      action: () => {
        if (!isAnyModalOpen.value) openPayModal()
      },
    },
    {
      keys: 'Esc',
      label: 'Batal / Tutup',
      action: () => {
        if (!isAnyModalOpen.value) {
          searchResults.value = []
          scanQuery.value = ''
          focusScanInput()
        }
      },
    },
  ]
)

onMounted(() => {
  focusScanInput()
})

onUnmounted(() => {
  if (searchTimer) clearTimeout(searchTimer)
})
</script>

<template>
  <section class="flex h-full flex-col gap-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <h2 class="text-xl font-bold text-slate-900">Kasir</h2>
        <p class="text-xs text-slate-600">
          Scan barcode atau ketik nama barang lalu Enter. Tekan Enter (saat scan kosong) atau F9
          untuk bayar.
        </p>
      </div>

      <button
        type="button"
        :disabled="cart.length === 0"
        class="rounded-md bg-emerald-600 px-5 py-2.5 text-sm font-bold text-white shadow-sm hover:bg-emerald-700 disabled:cursor-not-allowed disabled:opacity-50"
        @click="openPayModal"
      >
        Bayar (Enter / F9)
      </button>
    </div>

    <div
      v-if="pageError"
      role="alert"
      class="rounded-md border border-red-200 bg-red-50 px-4 py-2.5 text-sm text-red-700"
    >
      {{ pageError }}
    </div>

    <div
      v-if="lastSaleSuccess"
      role="status"
      class="flex flex-wrap items-center justify-between gap-2 rounded-md border border-emerald-300 bg-emerald-50 px-4 py-3 text-sm text-emerald-900"
    >
      <div>
        Transaksi <strong>{{ lastSaleSuccess.number }}</strong> berhasil! Total:
        <strong>{{ formatCurrency(lastSaleSuccess.total) }}</strong> · Bayar:
        <strong>{{ formatCurrency(lastSaleSuccess.paid) }}</strong> · Kembalian:
        <strong class="text-base text-emerald-700">
          {{ formatCurrency(lastSaleSuccess.change) }}
        </strong>
      </div>
      <div class="flex items-center gap-2">
        <button
          v-if="lastSaleReceipt"
          type="button"
          class="rounded border border-emerald-400 bg-white px-3 py-1 text-xs font-semibold text-emerald-800 hover:bg-emerald-100"
          @click="receiptModalOpen = true"
        >
          Cetak Struk
        </button>
        <button
          type="button"
          class="rounded border border-emerald-300 bg-white px-2 py-1 text-xs text-emerald-800 hover:bg-emerald-100"
          @click="lastSaleSuccess = null; focusScanInput()"
        >
          Tutup
        </button>
      </div>
    </div>

    <div class="relative">
      <label for="kasir-scan" class="sr-only">Scan barcode atau cari produk</label>
      <input
        id="kasir-scan"
        ref="scanInput"
        v-model="scanQuery"
        type="text"
        placeholder="Scan barcode atau ketik nama produk lalu Enter... (F4)"
        class="w-full rounded-lg border-2 border-blue-500 bg-white px-4 py-3 text-base font-medium text-slate-900 shadow-sm"
        @keydown="handleScanKeyDown"
      />

      <ul
        v-if="searchResults.length > 0"
        class="absolute z-20 mt-1 max-h-64 w-full overflow-auto rounded-md border border-slate-200 bg-white shadow-lg"
      >
        <li
          v-for="(prod, idx) in searchResults"
          :key="prod.id"
          class="flex cursor-pointer items-center justify-between px-4 py-2.5 text-sm"
          :class="idx === searchSelectedIndex ? 'bg-blue-50 text-blue-900' : 'hover:bg-slate-50'"
          @click="addProductToCart(prod)"
        >
          <div>
            <span class="font-mono text-xs text-slate-500">{{ prod.code }}</span>
            <span class="ml-2 font-semibold">{{ prod.name }}</span>
          </div>
          <div class="flex items-center gap-4 text-xs">
            <span :class="prod.stock <= 0 ? 'font-semibold text-red-600' : 'text-slate-600'">
              Stok: {{ prod.stock }} {{ prod.unit }}
            </span>
            <span class="font-bold text-slate-900">{{ formatCurrency(prod.sell_price) }}</span>
          </div>
        </li>
      </ul>
    </div>

    <div class="flex min-h-0 flex-1 flex-col overflow-hidden rounded-lg border border-slate-200 bg-white shadow-sm">
      <div class="flex-1 overflow-auto">
        <table class="min-w-full divide-y divide-slate-200 text-sm">
          <thead class="bg-slate-100 text-xs font-semibold uppercase text-slate-700">
            <tr>
              <th class="px-4 py-2.5 text-left">Produk</th>
              <th class="w-40 px-3 py-2.5 text-left">Satuan</th>
              <th class="w-32 px-3 py-2.5 text-right">Harga</th>
              <th class="w-28 px-3 py-2.5 text-right">Qty (F3)</th>
              <th class="w-36 px-4 py-2.5 text-right">Subtotal</th>
              <th class="w-20 px-3 py-2.5 text-right">Aksi</th>
            </tr>
          </thead>
          <tbody class="divide-y divide-slate-200 bg-white">
            <tr v-if="cart.length === 0">
              <td colspan="6" class="px-4 py-12 text-center text-sm text-slate-500">
                Keranjang masih kosong. Scan barcode atau ketik nama produk di atas.
              </td>
            </tr>
            <tr
              v-for="(item, idx) in cart"
              :key="item.key"
              class="cursor-pointer"
              :class="
                idx === selectedCartIndex
                  ? 'bg-blue-50 ring-1 ring-inset ring-blue-500'
                  : 'hover:bg-slate-50'
              "
              @click="selectedCartIndex = idx"
            >
              <td class="px-4 py-2.5">
                <div class="font-medium text-slate-900">{{ item.name }}</div>
                <div class="font-mono text-xs text-slate-500">
                  {{ item.code }} · Stok: {{ item.stock }} {{ item.baseUnit }}
                </div>
              </td>
              <td class="px-3 py-2.5">
                <select
                  v-model="item.selectedUnitId"
                  class="w-full rounded border border-slate-300 bg-white px-2 py-1 text-xs"
                  @change="handleCartUnitChange(item); focusScanInput()"
                >
                  <option
                    v-for="opt in item.unitOptions"
                    :key="opt.unitId ?? 'base'"
                    :value="opt.unitId"
                  >
                    {{ opt.label }}
                  </option>
                </select>
              </td>
              <td class="px-3 py-2.5 text-right text-slate-800">
                {{ formatCurrency(item.unitPrice) }}
              </td>
              <td class="px-3 py-2.5">
                <input
                  :ref="(el) => setQtyRef(el, idx)"
                  v-model.number="item.qty"
                  type="number"
                  min="0.01"
                  step="any"
                  class="w-full rounded border border-slate-300 bg-white px-2 py-1 text-right text-sm font-semibold"
                  @focus="selectedCartIndex = idx"
                  @keydown.enter.prevent="focusScanInput()"
                />
              </td>
              <td class="px-4 py-2.5 text-right font-bold text-slate-900">
                {{ formatCurrency(Number(item.qty || 0) * item.unitPrice) }}
              </td>
              <td class="px-3 py-2.5 text-right">
                <button
                  type="button"
                  class="rounded border border-red-200 bg-red-50 px-2 py-1 text-xs font-medium text-red-700 hover:bg-red-100"
                  @click.stop="requestDeleteCartItem(idx)"
                >
                  Hapus
                </button>
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <div class="flex flex-wrap items-center justify-between gap-4 border-t border-slate-200 bg-slate-50 px-5 py-3">
        <div class="text-xs text-slate-600">
          Jumlah item: <strong class="text-slate-900">{{ cart.length }}</strong>
        </div>
        <div class="text-right">
          <span class="text-sm font-medium text-slate-600">Total Belanja:</span>
          <span class="ml-2 text-2xl font-extrabold text-slate-900">
            {{ formatCurrency(totalBelanja) }}
          </span>
        </div>
      </div>
    </div>

    <BaseModal v-model="payModalOpen" title="Pembayaran (F9)">
      <form class="space-y-4" @submit.prevent="submitPayment">
        <div
          v-if="payError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ payError }}
        </div>

        <div class="rounded-md bg-slate-100 p-4 text-center">
          <div class="text-xs font-medium uppercase text-slate-600">Total Belanja</div>
          <div class="mt-1 text-3xl font-extrabold text-slate-900">
            {{ formatCurrency(totalBelanja) }}
          </div>
        </div>

        <div>
          <label for="uang-dibayar" class="block text-sm font-medium text-slate-700">
            Uang Dibayar
          </label>
          <input
            id="uang-dibayar"
            ref="payInput"
            v-model.number="paidAmount"
            data-autofocus
            type="number"
            min="0"
            step="1"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2.5 text-right text-xl font-bold text-slate-900"
          />

          <div class="mt-2 flex flex-wrap gap-1.5">
            <button
              type="button"
              class="rounded border border-slate-300 bg-slate-50 px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
              @click="paidAmount = totalBelanja"
            >
              Uang Pas
            </button>
            <button
              v-for="nominal in [10000, 20000, 50000, 100000]"
              :key="nominal"
              type="button"
              class="rounded border border-slate-300 bg-slate-50 px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
              @click="paidAmount = nominal"
            >
              {{ formatCurrency(nominal) }}
            </button>
          </div>
        </div>

        <div class="flex items-center justify-between rounded-md border border-slate-200 px-4 py-3">
          <span class="text-sm font-medium text-slate-700">Kembalian</span>
          <span
            class="text-xl font-extrabold"
            :class="changeAmount >= 0 ? 'text-emerald-700' : 'text-red-600'"
          >
            {{ formatCurrency(changeAmount) }}
          </span>
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="payModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="paying || changeAmount < 0"
            class="rounded-md bg-emerald-600 px-5 py-2 text-sm font-semibold text-white hover:bg-emerald-700 disabled:cursor-not-allowed disabled:opacity-50"
          >
            {{ paying ? 'Memproses...' : 'Selesaikan Bayar (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>

    <BaseModal v-model="deleteModalOpen" title="Hapus Item Keranjang">
      <div class="space-y-4">
        <p class="text-sm text-slate-700">
          Hapus
          <strong class="font-semibold text-slate-900">
            {{ cart[deletingIndex]?.name ?? 'item ini' }}
          </strong>
          dari keranjang?
        </p>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="deleteModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="button"
            data-autofocus
            class="rounded-md bg-red-600 px-4 py-2 text-sm font-semibold text-white hover:bg-red-700"
            @click="confirmDeleteCartItem"
          >
            Ya, Hapus (Enter)
          </button>
        </div>
      </div>
    </BaseModal>

    <Receipt58mmModal v-model="receiptModalOpen" :receipt="lastSaleReceipt" />
  </section>
</template>

