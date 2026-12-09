<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import Receipt58mmModal from '@/components/Receipt58mmModal.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { supabase } from '@/lib/supabase'
import type { Product } from '@/types/product'
import type { CashierSession, ReceiptData } from '@/types/sale'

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

function getMakassarToday(): string {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Makassar',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(new Date())
}

// Sesi Open Kasir
const loadingSession = ref(true)
const activeSession = ref<CashierSession | null>(null)
const openDate = ref(getMakassarToday())
const openCash = ref(0)
const openError = ref('')
const openingSession = ref(false)
const openCashInput = ref<HTMLInputElement | null>(null)

// Modal Tutup Kasir
const closeModalOpen = ref(false)
const sessionSalesTotal = ref(0)
const closingCashInput = ref(0)
const closingSession = ref(false)
const closeError = ref('')

// Modal Edit Sesi Open Kasir (jika salah tanggal / modal awal)
const editSessionModalOpen = ref(false)
const editSessionDate = ref('')
const editSessionCash = ref(0)
const editSessionError = ref('')
const savingEditSession = ref(false)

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
  () =>
    payModalOpen.value ||
    deleteModalOpen.value ||
    receiptModalOpen.value ||
    closeModalOpen.value ||
    editSessionModalOpen.value
)

const isStaleSession = computed(
  () => Boolean(activeSession.value && activeSession.value.transaction_date !== getMakassarToday())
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

async function fetchActiveSession() {
  loadingSession.value = true
  openError.value = ''
  try {
    const { data, error } = await supabase
      .from('cashier_sessions')
      .select('id, user_id, transaction_date, opening_cash, closing_cash, status, opened_at, closed_at')
      .eq('status', 'open')
      .order('opened_at', { ascending: false })
      .limit(1)
      .maybeSingle()

    if (error) {
      openError.value = 'Gagal memeriksa sesi kasir. Pastikan migration SQL sudah dijalankan.'
      activeSession.value = null
      return
    }

    if (data) {
      activeSession.value = {
        ...data,
        opening_cash: Number(data.opening_cash),
        closing_cash: data.closing_cash === null ? null : Number(data.closing_cash),
      }
      await focusScanInput()
    } else {
      activeSession.value = null
      openDate.value = getMakassarToday()
      openCash.value = 0
      await nextTick()
      openCashInput.value?.focus()
      openCashInput.value?.select()
    }
  } catch {
    openError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    loadingSession.value = false
  }
}

async function handleOpenCashier() {
  if (openingSession.value) return
  openError.value = ''

  const cash = Number(openCash.value)
  if (!openDate.value) {
    openError.value = 'Tanggal transaksi wajib diisi.'
    return
  }
  if (Number.isNaN(cash) || cash < 0) {
    openError.value = 'Modal awal tidak boleh negatif.'
    return
  }

  openingSession.value = true
  try {
    const { data, error } = await supabase
      .from('cashier_sessions')
      .insert({
        transaction_date: openDate.value,
        opening_cash: cash,
        status: 'open',
      })
      .select('id, user_id, transaction_date, opening_cash, closing_cash, status, opened_at, closed_at')
      .single()

    if (error || !data) {
      openError.value = error?.message || 'Gagal membuka sesi kasir.'
      return
    }

    activeSession.value = {
      ...data,
      opening_cash: Number(data.opening_cash),
      closing_cash: null,
    }
    await focusScanInput()
  } catch {
    openError.value = 'Gagal terhubung ke server. Periksa koneksi internet Anda.'
  } finally {
    openingSession.value = false
  }
}

async function openCloseCashierModal() {
  if (!activeSession.value) return
  closeError.value = ''
  closeModalOpen.value = true

  try {
    const { data, error } = await supabase
      .from('sales')
      .select('total')
      .eq('session_id', activeSession.value.id)
      .eq('status', 'completed')

    if (error) {
      closeError.value = 'Gagal menghitung total penjualan sesi.'
      return
    }

    const totalSales = (data ?? []).reduce((sum, row) => sum + Number(row.total), 0)
    sessionSalesTotal.value = totalSales
    closingCashInput.value = activeSession.value.opening_cash + totalSales
  } catch {
    closeError.value = 'Gagal terhubung ke server.'
  }
}

async function handleCloseCashier() {
  if (!activeSession.value || closingSession.value) return
  const closingCash = Number(closingCashInput.value)
  if (Number.isNaN(closingCash) || closingCash < 0) {
    closeError.value = 'Kas akhir tidak boleh negatif.'
    return
  }

  closingSession.value = true
  closeError.value = ''
  try {
    const { error } = await supabase
      .from('cashier_sessions')
      .update({
        status: 'closed',
        closing_cash: closingCash,
        closed_at: new Date().toISOString(),
      })
      .eq('id', activeSession.value.id)

    if (error) {
      closeError.value = 'Gagal menutup sesi kasir.'
      return
    }

    closeModalOpen.value = false
    activeSession.value = null
    cart.value = []
    lastSaleSuccess.value = null
    lastSaleReceipt.value = null
    openDate.value = getMakassarToday()
    openCash.value = 0
    await nextTick()
    openCashInput.value?.focus()
    openCashInput.value?.select()
  } catch {
    closeError.value = 'Gagal terhubung ke server.'
  } finally {
    closingSession.value = false
  }
}

function openEditSessionModal() {
  if (!activeSession.value) return
  editSessionDate.value = activeSession.value.transaction_date
  editSessionCash.value = activeSession.value.opening_cash
  editSessionError.value = ''
  editSessionModalOpen.value = true
}

async function handleSaveEditSession() {
  if (!activeSession.value || savingEditSession.value) return
  const cash = Number(editSessionCash.value)
  if (!editSessionDate.value) {
    editSessionError.value = 'Tanggal transaksi wajib diisi.'
    return
  }
  if (Number.isNaN(cash) || cash < 0) {
    editSessionError.value = 'Modal awal tidak boleh negatif.'
    return
  }

  savingEditSession.value = true
  editSessionError.value = ''
  try {
    const { data, error } = await supabase
      .from('cashier_sessions')
      .update({
        transaction_date: editSessionDate.value,
        opening_cash: cash,
      })
      .eq('id', activeSession.value.id)
      .select('id, user_id, transaction_date, opening_cash, closing_cash, status, opened_at, closed_at')
      .single()

    if (error || !data) {
      editSessionError.value = 'Gagal mengubah tanggal atau modal awal kasir.'
      return
    }

    activeSession.value = {
      ...data,
      opening_cash: Number(data.opening_cash),
      closing_cash: data.closing_cash === null ? null : Number(data.closing_cash),
    }
    editSessionModalOpen.value = false
    await focusScanInput()
  } catch {
    editSessionError.value = 'Gagal terhubung ke server.'
  } finally {
    savingEditSession.value = false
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
      p_session_id: activeSession.value?.id ?? null,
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
    await nextTick()
    receiptModalOpen.value = true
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
      key: 'F6',
      label: 'Ubah Tanggal / Modal',
      handler: () => {
        if (activeSession.value && !isAnyModalOpen.value) openEditSessionModal()
      },
    },
    {
      key: 'F8',
      label: 'Tutup Kasir',
      handler: () => {
        if (activeSession.value && !isAnyModalOpen.value) openCloseCashierModal()
      },
    },
    {
      key: 'F9',
      label: 'Bayar',
      handler: () => {
        if (activeSession.value && !isAnyModalOpen.value) openPayModal()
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
      keys: 'F6',
      label: 'Ubah Tgl/Modal',
      action: () => {
        if (activeSession.value && !isAnyModalOpen.value) openEditSessionModal()
      },
    },
    {
      keys: 'F8',
      label: 'Tutup Kasir',
      action: () => {
        if (activeSession.value && !isAnyModalOpen.value) openCloseCashierModal()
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

onMounted(async () => {
  await fetchActiveSession()
})

onUnmounted(() => {
  if (searchTimer) clearTimeout(searchTimer)
})
</script>

<template>
  <div v-if="loadingSession" class="flex h-full items-center justify-center text-sm text-slate-500">
    Memeriksa sesi kasir...
  </div>

  <section v-else-if="!activeSession" class="flex h-full items-center justify-center p-4">
    <div class="w-full max-w-md rounded-lg border border-slate-200 bg-white p-6 shadow-sm">
      <h2 class="text-xl font-bold text-slate-900">Open Kasir</h2>
      <p class="mt-1 text-xs text-slate-600">
        Tentukan tanggal transaksi dan modal awal kas laci sebelum mulai bertransaksi.
      </p>

      <div
        v-if="openError"
        role="alert"
        class="mt-4 rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
      >
        {{ openError }}
      </div>

      <form class="mt-4 space-y-4" @submit.prevent="handleOpenCashier">
        <div>
          <label for="open-tanggal" class="block text-sm font-medium text-slate-700">
            Tanggal Transaksi
          </label>
          <input
            id="open-tanggal"
            v-model="openDate"
            type="date"
            required
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            @keydown.enter.prevent="openCashInput?.focus(); openCashInput?.select()"
          />
        </div>

        <div>
          <label for="open-modal-awal" class="block text-sm font-medium text-slate-700">
            Modal Awal (Rp)
          </label>
          <input
            id="open-modal-awal"
            ref="openCashInput"
            v-model.number="openCash"
            type="number"
            min="0"
            step="1000"
            required
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-right text-lg font-bold text-slate-900"
          />
          <p class="mt-1 text-xs text-slate-500">
            Isi 0 jika tidak ada modal awal di laci. Tekan Enter untuk buka kasir.
          </p>
        </div>

        <button
          type="submit"
          :disabled="openingSession"
          class="w-full rounded-md bg-blue-600 px-4 py-2.5 text-sm font-semibold text-white hover:bg-blue-700 disabled:opacity-60"
        >
          {{ openingSession ? 'Membuka Kasir...' : 'Buka Kasir (Enter)' }}
        </button>
      </form>
    </div>
  </section>

  <section v-else class="flex h-full flex-col gap-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div>
        <div class="flex flex-wrap items-center gap-2">
          <h2 class="text-xl font-bold text-slate-900">Kasir</h2>
          <span class="rounded-full bg-slate-200 px-2.5 py-0.5 text-xs font-medium text-slate-800">
            Tanggal: {{ activeSession.transaction_date }} · Modal Awal:
            {{ formatCurrency(activeSession.opening_cash) }}
          </span>
        </div>
        <p class="text-xs text-slate-600">
          Scan barcode atau ketik nama barang lalu Enter. Tekan Enter (saat scan kosong) atau F9
          untuk bayar.
        </p>
      </div>

      <div class="flex items-center gap-2">
        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-3 py-2.5 text-xs font-semibold text-slate-700 hover:bg-slate-100"
          @click="openEditSessionModal"
        >
          Ubah Tanggal / Modal (F6)
        </button>
        <button
          type="button"
          class="rounded-md border border-slate-300 bg-white px-3 py-2.5 text-xs font-semibold text-slate-700 hover:bg-slate-100"
          @click="openCloseCashierModal"
        >
          Tutup Kasir (F8)
        </button>
        <button
          type="button"
          :disabled="cart.length === 0"
          class="rounded-md bg-emerald-600 px-5 py-2.5 text-sm font-bold text-white shadow-sm hover:bg-emerald-700 disabled:cursor-not-allowed disabled:opacity-50"
          @click="openPayModal"
        >
          Bayar (Enter / F9)
        </button>
      </div>
    </div>

    <div
      v-if="isStaleSession"
      role="alert"
      class="flex flex-wrap items-center justify-between gap-2 rounded-md border border-amber-300 bg-amber-50 px-4 py-2.5 text-xs text-amber-900"
    >
      <span>
        <strong>Perhatian:</strong> Sesi kasir tanggal
        <strong>{{ activeSession.transaction_date }}</strong> masih terbuka (lupa tutup kasir).
        Tutup sesi lama atau ubah tanggal sebelum melanjutkan transaksi.
      </span>
      <div class="flex items-center gap-2">
        <button
          type="button"
          class="rounded border border-amber-400 bg-white px-2.5 py-1 font-semibold text-amber-900 hover:bg-amber-100"
          @click="openEditSessionModal"
        >
          Ubah ke Hari Ini
        </button>
        <button
          type="button"
          class="rounded bg-amber-600 px-2.5 py-1 font-semibold text-white hover:bg-amber-700"
          @click="openCloseCashierModal"
        >
          Tutup Sesi Lama
        </button>
      </div>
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

    <BaseModal v-model="closeModalOpen" title="Tutup Kasir">
      <form v-if="activeSession" class="space-y-4" @submit.prevent="handleCloseCashier">
        <div
          v-if="closeError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ closeError }}
        </div>

        <div class="space-y-1.5 rounded-md bg-slate-100 p-3 text-xs text-slate-700">
          <div class="flex justify-between">
            <span>Tanggal Transaksi</span>
            <strong class="text-slate-900">{{ activeSession.transaction_date }}</strong>
          </div>
          <div class="flex justify-between">
            <span>Modal Awal</span>
            <strong class="text-slate-900">{{ formatCurrency(activeSession.opening_cash) }}</strong>
          </div>
          <div class="flex justify-between">
            <span>Total Penjualan Sesi Ini</span>
            <strong class="text-slate-900">{{ formatCurrency(sessionSalesTotal) }}</strong>
          </div>
          <div class="flex justify-between border-t border-slate-300 pt-1.5 text-sm">
            <span class="font-semibold text-slate-900">Perkiraan Kas Laci</span>
            <strong class="text-emerald-700">
              {{ formatCurrency(activeSession.opening_cash + sessionSalesTotal) }}
            </strong>
          </div>
        </div>

        <div>
          <label for="kas-akhir" class="block text-sm font-medium text-slate-700">
            Kas Akhir Aktual (Rp)
          </label>
          <input
            id="kas-akhir"
            v-model.number="closingCashInput"
            data-autofocus
            type="number"
            min="0"
            step="100"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-right text-lg font-bold text-slate-900"
          />
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="closeModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="closingSession"
            class="rounded-md bg-red-600 px-4 py-2 text-sm font-semibold text-white hover:bg-red-700 disabled:opacity-60"
          >
            {{ closingSession ? 'Menutup...' : 'Tutup Kasir (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>

    <BaseModal v-model="editSessionModalOpen" title="Ubah Tanggal / Modal Awal Kasir">
      <form class="space-y-4" @submit.prevent="handleSaveEditSession">
        <div
          v-if="editSessionError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ editSessionError }}
        </div>

        <div>
          <label for="edit-sesi-tanggal" class="block text-sm font-medium text-slate-700">
            Tanggal Transaksi
          </label>
          <input
            id="edit-sesi-tanggal"
            v-model="editSessionDate"
            data-autofocus
            type="date"
            required
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div>
          <label for="edit-sesi-modal" class="block text-sm font-medium text-slate-700">
            Modal Awal (Rp)
          </label>
          <input
            id="edit-sesi-modal"
            v-model.number="editSessionCash"
            type="number"
            min="0"
            step="1000"
            required
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-right text-lg font-bold text-slate-900"
          />
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="editSessionModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="savingEditSession"
            class="rounded-md bg-blue-600 px-4 py-2 text-sm font-semibold text-white hover:bg-blue-700 disabled:opacity-60"
          >
            {{ savingEditSession ? 'Menyimpan...' : 'Simpan Perubahan (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>
  </section>
</template>

