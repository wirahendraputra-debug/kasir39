<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, ref } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import Receipt58mmModal from '@/components/Receipt58mmModal.vue'
import {
  buildQuickReceiptPayload,
  executeQuickSaleCheckout,
  getMakassarToday,
  loadActiveCashierSession,
  loadActivePaymentMethods,
  loadOfflineCatalog,
  openNewCashierSession,
} from '@/composables/useCashierSession'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useOnlineStatus } from '@/composables/useOnlineStatus'
import { useToast } from '@/composables/useToast'
import { getMetaValue, setMetaValue } from '@/lib/offlineDb'
import { supabase } from '@/lib/supabase'
import { useMasterSyncStore } from '@/stores/masterSync'
import { useOutletStore } from '@/stores/outlet'
import { useSyncStore } from '@/stores/sync'
import type { Category } from '@/types/category'
import type { Product } from '@/types/product'
import type { CashierSession, PaymentMethod, ReceiptData } from '@/types/sale'
import { isTauriRuntime, printReceiptSilent } from '@/utils/tauriPrinter'

interface QuickCartItem {
  key: string
  productId: string | null
  name: string
  unit: string
  price: number
  buyPrice: number
  qty: number
  discountAmount: number
  note: string
  isManual: boolean
  isService: boolean
  isNonStock: boolean
}

const { isOnline } = useOnlineStatus()
const { showToast } = useToast()
const masterSyncStore = useMasterSyncStore()
const outletStore = useOutletStore()
const syncStore = useSyncStore()
const tauriDesktop = isTauriRuntime()

// Sesi kasir
const loadingSession = ref(true)
const activeSession = ref<CashierSession | null>(null)
const openDate = ref(getMakassarToday())
const openCash = ref(0)
const openingSession = ref(false)
const openError = ref('')
const openCashInput = ref<HTMLInputElement | null>(null)

// Katalog produk & kategori
const products = ref<Product[]>([])
const categories = ref<Category[]>([])
const loadingCatalog = ref(false)
const activeTab = ref<'all' | 'favorite' | string>('all')
const searchQuery = ref('')
const searchInput = ref<HTMLInputElement | null>(null)

// Buffer angka untuk "angka lalu klik produk = qty"
const qtyBuffer = ref('')
let qtyBufferTimer: ReturnType<typeof setTimeout> | null = null

// Mode Scan barcode (F3)
const scanMode = ref(false)
let scanBuffer = ''
let scanBufferTimer: ReturnType<typeof setTimeout> | null = null

function clearScanBuffer() {
  scanBuffer = ''
  if (scanBufferTimer) {
    clearTimeout(scanBufferTimer)
    scanBufferTimer = null
  }
}

function toggleScanMode() {
  scanMode.value = !scanMode.value
  clearQtyBuffer()
  clearScanBuffer()
  if (scanMode.value) {
    nextTick(() => {
      searchInput.value?.focus()
      searchInput.value?.select()
    })
  }
}

const pendingQty = computed(() => {
  const n = Number(qtyBuffer.value)
  return Number.isFinite(n) && n > 0 ? n : 1
})

function clearQtyBuffer() {
  qtyBuffer.value = ''
  if (qtyBufferTimer) {
    clearTimeout(qtyBufferTimer)
    qtyBufferTimer = null
  }
}

// Keranjang
const cart = ref<QuickCartItem[]>([])
const mobileCartOpen = ref(false)

// Gesture swipe kiri/kanan di mobile untuk pindah antara Katalog & Keranjang
let touchStartX = 0
let touchStartY = 0
let touchStartedInCategoryTabs = false

function handleQuickTouchStart(event: TouchEvent) {
  if (event.touches.length !== 1) return
  const target = event.target as HTMLElement | null
  touchStartedInCategoryTabs = Boolean(target?.closest('[data-category-tabs]'))
  touchStartX = event.touches[0].clientX
  touchStartY = event.touches[0].clientY
}

function handleQuickTouchEnd(event: TouchEvent) {
  if (touchStartedInCategoryTabs || event.changedTouches.length !== 1) return
  if (typeof window !== 'undefined' && window.innerWidth >= 1024) return
  const dx = event.changedTouches[0].clientX - touchStartX
  const dy = event.changedTouches[0].clientY - touchStartY
  if (Math.abs(dx) < 60 || Math.abs(dx) < Math.abs(dy) * 1.4) return
  if (dx < 0 && !mobileCartOpen.value) {
    mobileCartOpen.value = true
  } else if (dx > 0 && mobileCartOpen.value) {
    mobileCartOpen.value = false
  }
}

const cartQtyByProductId = computed(() => {
  const map = new Map<string, number>()
  for (const item of cart.value) {
    if (item.productId) {
      map.set(item.productId, Number(((map.get(item.productId) ?? 0) + item.qty).toFixed(2)))
    }
  }
  return map
})

// Modal edit item keranjang (qty, diskon, catatan)
const editModalOpen = ref(false)
const editingKey = ref('')
const editQty = ref(1)
const editDiscountType = ref<'rp' | 'percent'>('rp')
const editDiscountValue = ref(0)
const editNote = ref('')
const editQtyInput = ref<HTMLInputElement | null>(null)

// Pembayaran & Struk
const paymentMethods = ref<PaymentMethod[]>([])
const payModalOpen = ref(false)
const selectedPaymentMethodCode = ref('tunai')
const paidAmount = ref(0)
const paymentReference = ref('')
const paying = ref(false)
const requestId = ref(crypto.randomUUID())
const payInput = ref<HTMLInputElement | null>(null)
const paymentRefInput = ref<HTMLInputElement | null>(null)

const lastSaleReceipt = ref<ReceiptData | null>(null)
const receiptModalOpen = ref(false)
const printingReceipt = ref(false)
const lastPrintFailed = ref(false)

// Hold Pesanan (disimpan lokal di IndexedDB/Dexie agar jalan saat offline)
interface HeldOrder {
  id: string
  label: string
  items: QuickCartItem[]
  total: number
  createdAt: string
}

const HELD_ORDERS_META_KEY = 'quick_cashier_held_orders_v1'
const heldOrders = ref<HeldOrder[]>([])
const holdModalOpen = ref(false)
const holdLabelInput = ref('')
const holdLabelEl = ref<HTMLInputElement | null>(null)

// Item Manual (jasa / barang belum terdaftar)
const manualModalOpen = ref(false)
const manualName = ref('')
const manualPrice = ref(0)
const manualQty = ref(1)
const manualNote = ref('')
const manualNameInput = ref<HTMLInputElement | null>(null)

const activePaymentMethod = computed(
  () =>
    paymentMethods.value.find((m) => m.code === selectedPaymentMethodCode.value) ??
    paymentMethods.value[0] ?? {
      id: 'default-tunai',
      code: 'tunai',
      name: 'Tunai',
      kind: 'tunai' as const,
      is_active: true,
      sort_order: 1,
      account_id: null,
      created_at: '',
    }
)

const isCashPayment = computed(() => activePaymentMethod.value.kind === 'tunai')

const quickDenominations = computed(() => {
  const base = [10000, 20000, 50000, 100000]
  if (totalBelanja.value > 100000) {
    const rounded = Math.ceil(totalBelanja.value / 50000) * 50000
    if (!base.includes(rounded)) base.push(rounded)
  }
  return base
})

const changeAmount = computed(() => {
  if (!isCashPayment.value) return 0
  return Math.max(0, Number(paidAmount.value || 0) - totalBelanja.value)
})

function formatCurrency(value: number): string {
  return new Intl.NumberFormat('id-ID', {
    style: 'currency',
    currency: 'IDR',
    maximumFractionDigits: 0,
  }).format(value)
}

function getInitials(name: string): string {
  const words = name.trim().split(/\s+/).filter(Boolean)
  if (words.length === 0) return '?'
  if (words.length === 1) return words[0].slice(0, 2).toUpperCase()
  return (words[0][0] + words[1][0]).toUpperCase()
}

const AVATAR_COLORS = [
  'bg-teal-100 text-teal-800',
  'bg-emerald-100 text-emerald-800',
  'bg-sky-100 text-sky-800',
  'bg-amber-100 text-amber-800',
  'bg-rose-100 text-rose-800',
  'bg-indigo-100 text-indigo-800',
]

function avatarColorClass(name: string): string {
  let hash = 0
  for (let i = 0; i < name.length; i++) {
    hash = (hash * 31 + name.charCodeAt(i)) | 0
  }
  return AVATAR_COLORS[Math.abs(hash) % AVATAR_COLORS.length]
}

const filteredProducts = computed(() => {
  const q = searchQuery.value.trim().toLowerCase()
  return products.value.filter((p) => {
    if (activeTab.value === 'favorite' && !p.is_favorite) return false
    if (
      activeTab.value !== 'all' &&
      activeTab.value !== 'favorite' &&
      p.category_id !== activeTab.value
    ) {
      return false
    }
    if (!q) return true
    return p.name.toLowerCase().includes(q) || p.code.toLowerCase().includes(q)
  })
})

function itemLineTotal(item: QuickCartItem): number {
  const gross = Math.round(item.qty * item.price)
  const disc = Math.min(gross, Math.max(0, Math.round(item.discountAmount)))
  return gross - disc
}

const totalDiscount = computed(() =>
  cart.value.reduce((sum, item) => {
    const gross = Math.round(item.qty * item.price)
    return sum + Math.min(gross, Math.max(0, Math.round(item.discountAmount)))
  }, 0)
)

const totalBelanja = computed(() =>
  cart.value.reduce((sum, item) => sum + itemLineTotal(item), 0)
)

const totalItemsCount = computed(() =>
  cart.value.reduce((sum, item) => sum + item.qty, 0)
)

async function refreshCatalog(pullRemote = false) {
  loadingCatalog.value = true
  try {
    if (pullRemote && isOnline.value) {
      await masterSyncStore.pullMasterData()
    }
    const data = await loadOfflineCatalog()
    products.value = data.products
    categories.value = data.categories
  } finally {
    loadingCatalog.value = false
  }
}

async function initSession() {
  loadingSession.value = true
  openError.value = ''
  try {
    const res = await loadActiveCashierSession(isOnline.value)
    activeSession.value = res.session
    openError.value = res.error
    if (!res.session) {
      openDate.value = getMakassarToday()
      openCash.value = 0
      await nextTick()
      openCashInput.value?.focus()
      openCashInput.value?.select()
    } else {
      await refreshCatalog(products.value.length === 0)
    }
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
    const res = await openNewCashierSession(openDate.value, cash)
    if (res.error || !res.session) {
      openError.value = res.error || 'Gagal membuka kasir.'
      return
    }
    activeSession.value = res.session
    showToast('Sesi kasir dibuka.', 'success')
    await refreshCatalog(true)
  } finally {
    openingSession.value = false
  }
}

function addProductToCart(product: Product) {
  const qtyToAdd = pendingQty.value
  clearQtyBuffer()

  const existing = cart.value.find(
    (item) =>
      !item.isManual &&
      item.productId === product.id &&
      item.discountAmount === 0 &&
      !item.note
  )

  if (existing) {
    existing.qty = Number((existing.qty + qtyToAdd).toFixed(2))
    return
  }

  const isServiceOnly =
    product.product_type === 'service' || Boolean(product.is_service)
  const isNonStock =
    isServiceOnly || product.product_type === 'normal'

  cart.value.push({
    key: `${product.id}-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
    productId: product.id,
    name: product.name,
    unit: product.unit || 'pcs',
    price: product.sell_price,
    buyPrice: isNonStock ? 0 : product.buy_price,
    qty: qtyToAdd,
    discountAmount: 0,
    note: '',
    isManual: false,
    isService: isServiceOnly,
    isNonStock,
  })
}

function incrementCartItem(item: QuickCartItem) {
  item.qty = Number((item.qty + 1).toFixed(2))
}

function decrementCartItem(item: QuickCartItem) {
  if (item.qty <= 1) {
    removeCartItem(item.key)
    return
  }
  item.qty = Number((item.qty - 1).toFixed(2))
}

function removeCartItem(key: string) {
  cart.value = cart.value.filter((it) => it.key !== key)
}

function clearCart() {
  if (cart.value.length === 0) return
  cart.value = []
}

function openEditCartItem(item: QuickCartItem) {
  editingKey.value = item.key
  editQty.value = item.qty
  editDiscountType.value = 'rp'
  editDiscountValue.value = item.discountAmount
  editNote.value = item.note
  editModalOpen.value = true
  nextTick(() => {
    editQtyInput.value?.focus()
    editQtyInput.value?.select()
  })
}

function saveEditCartItem() {
  const target = cart.value.find((it) => it.key === editingKey.value)
  if (!target) {
    editModalOpen.value = false
    return
  }
  const qty = Number(editQty.value)
  if (Number.isNaN(qty) || qty <= 0) {
    showToast('Qty harus lebih dari 0.', 'error')
    return
  }

  const gross = Math.round(qty * target.price)
  const rawDisc = Number(editDiscountValue.value) || 0
  let discRp = 0
  if (rawDisc > 0) {
    discRp =
      editDiscountType.value === 'percent'
        ? Math.round((gross * Math.min(100, rawDisc)) / 100)
        : Math.round(rawDisc)
  }
  discRp = Math.min(gross, Math.max(0, discRp))

  target.qty = Number(qty.toFixed(2))
  target.discountAmount = discRp
  target.note = editNote.value.trim()
  editModalOpen.value = false
}

async function loadHeldOrders() {
  const list = await getMetaValue<HeldOrder[]>(HELD_ORDERS_META_KEY, [])
  heldOrders.value = Array.isArray(list) ? list : []
}

async function persistHeldOrders() {
  await setMetaValue(HELD_ORDERS_META_KEY, heldOrders.value)
}

function openHoldModal() {
  holdLabelInput.value = ''
  holdModalOpen.value = true
  if (cart.value.length > 0) {
    nextTick(() => {
      holdLabelEl.value?.focus()
    })
  }
}

async function saveCurrentCartToHold() {
  if (cart.value.length === 0) {
    showToast('Keranjang masih kosong.', 'error')
    return
  }
  const rawLabel = holdLabelInput.value.trim()
  const label =
    rawLabel ||
    `Order #${heldOrders.value.length + 1} (${new Date().toLocaleTimeString('id-ID', {
      timeZone: 'Asia/Makassar',
      hour: '2-digit',
      minute: '2-digit',
    })})`

  const entry: HeldOrder = {
    id: crypto.randomUUID(),
    label,
    items: JSON.parse(JSON.stringify(cart.value)) as QuickCartItem[],
    total: totalBelanja.value,
    createdAt: new Date().toISOString(),
  }

  heldOrders.value = [entry, ...heldOrders.value]
  await persistHeldOrders()
  cart.value = []
  mobileCartOpen.value = false
  holdLabelInput.value = ''
  holdModalOpen.value = false
  showToast(`Pesanan "${label}" disimpan ke List Order.`, 'success')
}

async function quickSaveOrder() {
  if (cart.value.length === 0) {
    openHoldModal()
    return
  }
  await saveCurrentCartToHold()
}

async function restoreHeldOrder(order: HeldOrder) {
  if (cart.value.length > 0) {
    const autoLabel = `Antrean ${new Date().toLocaleTimeString('id-ID', {
      hour: '2-digit',
      minute: '2-digit',
    })}`
    const currentSnapshot: HeldOrder = {
      id: crypto.randomUUID(),
      label: autoLabel,
      items: JSON.parse(JSON.stringify(cart.value)) as QuickCartItem[],
      total: totalBelanja.value,
      createdAt: new Date().toISOString(),
    }
    heldOrders.value = [
      currentSnapshot,
      ...heldOrders.value.filter((h) => h.id !== order.id),
    ]
  } else {
    heldOrders.value = heldOrders.value.filter((h) => h.id !== order.id)
  }

  cart.value = JSON.parse(JSON.stringify(order.items)) as QuickCartItem[]
  await persistHeldOrders()
  holdModalOpen.value = false
  showToast(`Pesanan "${order.label}" dimuat kembali ke keranjang.`, 'success')
}

const deleteOrderPinModalOpen = ref(false)
const pendingDeleteOrder = ref<HeldOrder | null>(null)
const deleteOrderPinInput = ref('')
const deleteOrderPinError = ref('')
const verifyingDeleteOrderPin = ref(false)

function requestDeleteHeldOrder(order: HeldOrder) {
  pendingDeleteOrder.value = order
  deleteOrderPinInput.value = ''
  deleteOrderPinError.value = ''
  deleteOrderPinModalOpen.value = true
}

async function confirmDeleteHeldOrder() {
  if (verifyingDeleteOrderPin.value || !pendingDeleteOrder.value) return
  const pin = deleteOrderPinInput.value.trim()
  if (!pin) {
    deleteOrderPinError.value = 'PIN Admin wajib diisi untuk menghapus pesanan.'
    return
  }
  if (!isOnline.value) {
    deleteOrderPinError.value = 'Verifikasi PIN membutuhkan koneksi internet.'
    return
  }
  verifyingDeleteOrderPin.value = true
  deleteOrderPinError.value = ''
  try {
    const { error } = await supabase.rpc('verify_admin_pin', { p_pin: pin })
    if (error) {
      deleteOrderPinError.value = error.message || 'PIN Admin salah.'
      deleteOrderPinInput.value = ''
      return
    }
    const targetId = pendingDeleteOrder.value.id
    const targetLabel = pendingDeleteOrder.value.label
    heldOrders.value = heldOrders.value.filter((h) => h.id !== targetId)
    await persistHeldOrders()
    deleteOrderPinModalOpen.value = false
    pendingDeleteOrder.value = null
    showToast(`Pesanan "${targetLabel}" dihapus dari List Order.`, 'info')
  } catch {
    deleteOrderPinError.value = 'Gagal memverifikasi PIN ke server.'
  } finally {
    verifyingDeleteOrderPin.value = false
  }
}

function openManualItemModal() {
  manualName.value = ''
  manualPrice.value = 0
  manualQty.value = 1
  manualNote.value = ''
  manualModalOpen.value = true
  nextTick(() => {
    manualNameInput.value?.focus()
  })
}

function addManualItemToCart() {
  const name = manualName.value.trim()
  const price = Number(manualPrice.value)
  const qty = Number(manualQty.value)

  if (!name) {
    showToast('Nama item/jasa wajib diisi.', 'error')
    manualNameInput.value?.focus()
    return
  }
  if (Number.isNaN(price) || price < 0) {
    showToast('Harga item tidak boleh negatif.', 'error')
    return
  }
  if (Number.isNaN(qty) || qty <= 0) {
    showToast('Qty harus lebih dari 0.', 'error')
    return
  }

  cart.value.push({
    key: `manual-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`,
    productId: null,
    name,
    unit: 'item',
    price,
    buyPrice: 0,
    qty: Number(qty.toFixed(2)),
    discountAmount: 0,
    note: manualNote.value.trim(),
    isManual: true,
    isService: true,
    isNonStock: true,
  })

  manualModalOpen.value = false
  showToast(`"${name}" ditambahkan ke keranjang.`, 'success')
}

function selectPaymentMethod(code: string) {
  selectedPaymentMethodCode.value = code
  const method = paymentMethods.value.find((m) => m.code === code)
  if (method && method.kind !== 'tunai') {
    paidAmount.value = totalBelanja.value
    nextTick(() => {
      paymentRefInput.value?.focus()
      paymentRefInput.value?.select()
    })
  } else {
    nextTick(() => {
      payInput.value?.focus()
      payInput.value?.select()
    })
  }
}

async function openPayModal() {
  if (cart.value.length === 0) {
    showToast('Keranjang masih kosong.', 'error')
    return
  }
  if (paymentMethods.value.length === 0) {
    paymentMethods.value = await loadActivePaymentMethods()
  }
  selectedPaymentMethodCode.value = paymentMethods.value[0]?.code ?? 'tunai'
  paidAmount.value = totalBelanja.value
  paymentReference.value = ''
  payModalOpen.value = true
  await nextTick()
  payInput.value?.focus()
  payInput.value?.select()
}

async function trySilentPrintReceipt(receipt: ReceiptData, isReprint = false): Promise<boolean> {
  if (printingReceipt.value) return false
  printingReceipt.value = true
  try {
    await printReceiptSilent(buildQuickReceiptPayload(receipt, outletStore.profile, isReprint))
    lastPrintFailed.value = false
    if (isReprint) {
      receiptModalOpen.value = false
      showToast('Struk berhasil dicetak ulang.', 'success')
    }
    return true
  } catch (err) {
    lastPrintFailed.value = true
    const msg = err instanceof Error ? err.message : 'Gagal mencetak struk ke printer.'
    showToast(
      `Transaksi tersimpan, tetapi cetak gagal: ${msg}. Klik Cetak Ulang untuk mencoba lagi.`,
      'error',
      7000
    )
    receiptModalOpen.value = true
    return false
  } finally {
    printingReceipt.value = false
  }
}

async function handleReprintLastReceipt() {
  if (!lastSaleReceipt.value) return
  await trySilentPrintReceipt(lastSaleReceipt.value, true)
}

async function submitQuickPayment() {
  if (paying.value || !payModalOpen.value || cart.value.length === 0) return

  const paid = isCashPayment.value ? Number(paidAmount.value) : totalBelanja.value
  if (Number.isNaN(paid) || paid < totalBelanja.value) {
    showToast('Uang dibayar kurang dari total belanja.', 'error')
    payInput.value?.focus()
    payInput.value?.select()
    return
  }

  paying.value = true
  try {
    const res = await executeQuickSaleCheckout({
      isOnline: isOnline.value,
      requestId: requestId.value,
      sessionId: activeSession.value?.id ?? null,
      items: cart.value,
      total: totalBelanja.value,
      paid,
      paymentMethodCode: activePaymentMethod.value.code,
      paymentMethodName: activePaymentMethod.value.name,
      paymentReference: isCashPayment.value ? '' : paymentReference.value.trim(),
      refreshSyncRecords: () => syncStore.refreshRecords(),
    })

    if (!res.ok || !res.receipt) {
      showToast(res.error || 'Gagal menyimpan transaksi.', 'error')
      return
    }

    lastSaleReceipt.value = res.receipt
    cart.value = []
    requestId.value = crypto.randomUUID()
    payModalOpen.value = false
    await refreshCatalog(false)

    showToast(
      `Transaksi ${res.receipt.number} berhasil! Kembalian: ${formatCurrency(res.receipt.change)}`,
      'success',
      5000
    )

    await nextTick()
    if (tauriDesktop) {
      await trySilentPrintReceipt(res.receipt, false)
    } else {
      receiptModalOpen.value = true
    }
  } finally {
    paying.value = false
  }
}

function processScannedCode(rawCode: string, fromSearchInput = false) {
  const raw = rawCode.trim()
  if (!raw) return
  const q = raw.toLowerCase()
  const exact = products.value.find((p) => p.code.trim().toLowerCase() === q)
  if (exact) {
    addProductToCart(exact)
    if (fromSearchInput) {
      searchQuery.value = ''
    }
    return
  }
  if (fromSearchInput && filteredProducts.value.length === 1) {
    addProductToCart(filteredProducts.value[0])
    searchQuery.value = ''
    return
  }
  if (scanMode.value || !fromSearchInput) {
    showToast(`Barang dengan kode "${raw}" tidak ditemukan.`, 'error')
    if (fromSearchInput) {
      searchInput.value?.select()
    }
  }
}

function handleSearchEnter() {
  processScannedCode(searchQuery.value, true)
}

function handleDigitKeyForQty(event: KeyboardEvent) {
  if (
    editModalOpen.value ||
    payModalOpen.value ||
    receiptModalOpen.value ||
    holdModalOpen.value ||
    manualModalOpen.value ||
    !activeSession.value
  ) {
    return
  }
  const target = event.target as HTMLElement | null
  if (
    target &&
    (target.tagName === 'INPUT' ||
      target.tagName === 'TEXTAREA' ||
      target.tagName === 'SELECT')
  ) {
    return
  }

  // Jika Mode Scan aktif, tangkap input scanner global di luar input
  if (scanMode.value) {
    if (event.ctrlKey || event.altKey || event.metaKey) return
    if (event.key === 'Enter') {
      if (scanBuffer.trim().length > 0) {
        event.preventDefault()
        const code = scanBuffer.trim()
        clearScanBuffer()
        processScannedCode(code, false)
      }
      return
    }
    if (event.key.length === 1) {
      scanBuffer += event.key
      if (scanBufferTimer) clearTimeout(scanBufferTimer)
      scanBufferTimer = setTimeout(() => {
        scanBuffer = ''
      }, 400)
    }
    return
  }

  if (/^[0-9]$/.test(event.key) && !event.ctrlKey && !event.altKey && !event.metaKey) {
    if (qtyBuffer.value.length < 3) {
      qtyBuffer.value += event.key
    }
    if (qtyBufferTimer) clearTimeout(qtyBufferTimer)
    qtyBufferTimer = setTimeout(() => {
      qtyBuffer.value = ''
    }, 4000)
  }
}

useKeyboardShortcuts(
  [
    {
      key: 'F2',
      label: 'Cari Produk',
      allowInInput: true,
      handler: () => {
        if (
          !editModalOpen.value &&
          !payModalOpen.value &&
          !receiptModalOpen.value &&
          !holdModalOpen.value &&
          !manualModalOpen.value &&
          activeSession.value
        ) {
          searchInput.value?.focus()
          searchInput.value?.select()
        }
      },
    },
    {
      key: 'F3',
      label: 'Mode Scan',
      allowInInput: true,
      handler: () => {
        if (
          !editModalOpen.value &&
          !payModalOpen.value &&
          !receiptModalOpen.value &&
          !holdModalOpen.value &&
          !manualModalOpen.value &&
          activeSession.value
        ) {
          toggleScanMode()
        }
      },
    },
    {
      key: 'F4',
      label: 'Simpan Order',
      allowInInput: true,
      handler: () => {
        if (
          !editModalOpen.value &&
          !payModalOpen.value &&
          !receiptModalOpen.value &&
          !holdModalOpen.value &&
          !manualModalOpen.value &&
          activeSession.value
        ) {
          void quickSaveOrder()
        }
      },
    },
    {
      key: 'F6',
      label: 'List Order',
      allowInInput: true,
      handler: () => {
        if (
          !editModalOpen.value &&
          !payModalOpen.value &&
          !receiptModalOpen.value &&
          !holdModalOpen.value &&
          !manualModalOpen.value &&
          activeSession.value
        ) {
          openHoldModal()
        }
      },
    },
    {
      key: 'F8',
      label: 'Bayar',
      allowInInput: true,
      handler: () => {
        if (
          !editModalOpen.value &&
          !payModalOpen.value &&
          !receiptModalOpen.value &&
          !holdModalOpen.value &&
          !manualModalOpen.value &&
          activeSession.value
        ) {
          void openPayModal()
        }
      },
    },
    {
      key: 'Escape',
      label: 'Reset',
      allowInInput: true,
      handler: () => {
        if (deleteOrderPinModalOpen.value) {
          deleteOrderPinModalOpen.value = false
          return
        }
        if (payModalOpen.value) {
          payModalOpen.value = false
          return
        }
        if (receiptModalOpen.value) {
          receiptModalOpen.value = false
          return
        }
        if (holdModalOpen.value) {
          holdModalOpen.value = false
          return
        }
        if (manualModalOpen.value) {
          manualModalOpen.value = false
          return
        }
        if (editModalOpen.value) {
          editModalOpen.value = false
          return
        }
        if (qtyBuffer.value) {
          clearQtyBuffer()
          return
        }
        if (searchQuery.value) {
          searchQuery.value = ''
        }
      },
    },
  ],
  [
    { keys: 'Angka + Klik', label: 'Qty Cepat' },
    { keys: 'F2', label: 'Cari' },
    { keys: 'F3', label: 'Mode Scan' },
    { keys: 'F4', label: 'Simpan' },
    { keys: 'F6', label: 'List Order' },
    { keys: 'F8', label: 'Bayar' },
    { keys: 'Esc', label: 'Batal' },
  ]
)

onMounted(async () => {
  window.addEventListener('keydown', handleDigitKeyForQty)
  paymentMethods.value = await loadActivePaymentMethods()
  await loadHeldOrders()
  await initSession()
})

onUnmounted(() => {
  window.removeEventListener('keydown', handleDigitKeyForQty)
  clearQtyBuffer()
})
</script>

<template>
  <section v-if="loadingSession" class="flex h-full items-center justify-center">
    <div class="text-sm text-slate-600">Memeriksa sesi kasir...</div>
  </section>

  <section v-else-if="!activeSession" class="mx-auto max-w-md py-8">
    <div class="rounded-xl border border-slate-200 bg-white p-6 shadow-sm">
      <h2 class="text-xl font-bold text-slate-900">Buka Kasir Cepat</h2>
      <p class="mt-1 text-xs text-slate-600">
        Masukkan tanggal transaksi dan modal awal sebelum memulai transaksi.
      </p>

      <div
        v-if="openError"
        role="alert"
        class="mt-3 rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
      >
        {{ openError }}
      </div>

      <form class="mt-4 space-y-4" @submit.prevent="handleOpenCashier">
        <div>
          <label for="qc-open-date" class="block text-xs font-semibold text-slate-700">
            Tanggal Transaksi
          </label>
          <input
            id="qc-open-date"
            v-model="openDate"
            type="date"
            required
            class="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>
        <div>
          <label for="qc-open-cash" class="block text-xs font-semibold text-slate-700">
            Modal Awal (Rp)
          </label>
          <input
            id="qc-open-cash"
            ref="openCashInput"
            v-model.number="openCash"
            type="number"
            min="0"
            step="100"
            class="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2 text-right text-lg font-bold text-slate-900"
          />
          <div class="mt-1.5 flex items-center justify-between rounded-md bg-teal-50 px-3 py-1.5 text-xs">
            <span class="text-teal-800">Nominal terbaca:</span>
            <span class="font-bold text-teal-900">{{ formatCurrency(Number(openCash) || 0) }}</span>
          </div>
        </div>
        <button
          type="submit"
          :disabled="openingSession"
          class="w-full rounded-lg bg-teal-700 px-4 py-2.5 text-sm font-semibold text-white hover:bg-teal-800 disabled:opacity-60"
        >
          {{ openingSession ? 'Membuka Kasir...' : 'Buka Kasir (Enter)' }}
        </button>
      </form>
    </div>
  </section>

  <!-- Tampilan Utama Kasir Cepat (Desktop 2-kolom + Portrait Moka/Majoo style) -->
  <section
    v-else
    class="flex h-full min-h-0 flex-col gap-2.5 overflow-hidden lg:grid lg:grid-cols-12 lg:gap-3"
    @touchstart.passive="handleQuickTouchStart"
    @touchend.passive="handleQuickTouchEnd"
  >
    <!-- Kiri: Pencarian, Tab Kategori, dan Grid Produk -->
    <div
      class="min-h-0 flex-1 flex-col gap-2.5 overflow-hidden lg:col-span-7"
      :class="mobileCartOpen ? 'hidden lg:flex' : 'flex'"
    >
      <!-- Bar Pencarian + Tombol Scan/Refresh -->
      <div class="flex shrink-0 flex-wrap items-center gap-2">
        <div class="relative min-w-[200px] flex-1">
          <input
            ref="searchInput"
            v-model="searchQuery"
            type="search"
            :placeholder="
              scanMode
                ? 'MODE SCAN AKTIF: Scan barcode atau ketik kode lalu Enter... (F2)'
                : 'Cari nama produk / scan kode + Enter... (F2)'
            "
            class="w-full rounded-lg bg-white px-3.5 py-2 text-sm text-slate-900 placeholder-slate-400 focus:outline-none"
            :class="
              scanMode
                ? 'border-2 border-teal-600 ring-2 ring-teal-500/20'
                : 'border border-slate-300 focus:border-teal-600'
            "
            @keydown.enter.prevent="handleSearchEnter"
          />
        </div>
        <button
          type="button"
          class="shrink-0 rounded-lg border px-3 py-2 text-xs font-bold transition-colors"
          :class="
            scanMode
              ? 'border-teal-700 bg-teal-700 text-white shadow-sm hover:bg-teal-800'
              : 'border-slate-300 bg-white text-slate-700 hover:bg-slate-50'
          "
          @click="toggleScanMode"
        >
          {{ scanMode ? 'Mode Scan: ON (F3)' : 'Mode Scan (F3)' }}
        </button>
        <div
          v-if="qtyBuffer"
          class="flex items-center gap-1.5 rounded-lg border border-amber-300 bg-amber-50 px-3 py-2 text-xs font-bold text-amber-900"
        >
          <span>Qty: {{ qtyBuffer }}</span>
          <button
            type="button"
            class="rounded px-1 text-amber-700 hover:bg-amber-200"
            @click="clearQtyBuffer"
          >
            ×
          </button>
        </div>
        <button
          type="button"
          :disabled="loadingCatalog"
          class="shrink-0 rounded-lg border border-slate-300 bg-white px-3 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50 disabled:opacity-50"
          @click="refreshCatalog(true)"
        >
          {{ loadingCatalog ? 'Memuat...' : 'Refresh' }}
        </button>
        <button
          type="button"
          class="inline-flex shrink-0 items-center gap-1 rounded-lg border border-slate-300 bg-white px-3 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-50 lg:hidden"
          @click="openHoldModal"
        >
          <span>Order</span>
          <span
            v-if="heldOrders.length > 0"
            class="rounded-full bg-teal-600 px-1.5 py-0.5 text-[10px] font-bold leading-none text-white"
          >
            {{ heldOrders.length }}
          </span>
        </button>
      </div>

      <!-- Tab Kategori & Favorit -->
      <div data-category-tabs class="flex shrink-0 items-center gap-1.5 overflow-x-auto pb-0.5">
        <button
          type="button"
          class="shrink-0 rounded-lg px-3.5 py-2 text-xs font-semibold transition"
          :class="
            activeTab === 'all'
              ? 'bg-teal-700 text-white shadow-sm'
              : 'border border-slate-200 bg-white text-slate-700 hover:bg-slate-50'
          "
          @click="activeTab = 'all'"
        >
          Semua
        </button>
        <button
          type="button"
          class="shrink-0 rounded-lg px-3.5 py-2 text-xs font-semibold transition"
          :class="
            activeTab === 'favorite'
              ? 'bg-amber-500 text-white shadow-sm'
              : 'border border-slate-200 bg-white text-slate-700 hover:bg-slate-50'
          "
          @click="activeTab = 'favorite'"
        >
          ★ Favorit
        </button>
        <button
          v-for="cat in categories"
          :key="cat.id"
          type="button"
          class="shrink-0 rounded-lg px-3.5 py-2 text-xs font-semibold transition"
          :class="
            activeTab === cat.id
              ? 'bg-teal-700 text-white shadow-sm'
              : 'border border-slate-200 bg-white text-slate-700 hover:bg-slate-50'
          "
          @click="activeTab = cat.id"
        >
          {{ cat.name }}
        </button>
      </div>

      <!-- Grid Tombol Produk Besar -->
      <div class="min-h-0 flex-1 overflow-y-auto pb-28 pr-1 lg:pb-0">
        <div
          v-if="filteredProducts.length === 0"
          class="flex h-40 items-center justify-center rounded-xl border border-dashed border-slate-300 bg-white text-xs text-slate-500"
        >
          Tidak ada produk yang cocok.
        </div>

        <div v-else class="grid grid-cols-2 gap-2.5 sm:grid-cols-3 xl:grid-cols-4">
          <button
            v-for="prod in filteredProducts"
            :key="prod.id"
            type="button"
            class="group flex flex-col overflow-hidden rounded-xl border border-slate-200 bg-white text-left shadow-sm transition hover:border-teal-500 hover:shadow active:scale-[0.98]"
            @click="addProductToCart(prod)"
          >
            <div class="relative h-24 w-full shrink-0 overflow-hidden border-b border-slate-100 bg-slate-50">
              <img
                v-if="prod.image_url"
                :src="prod.image_url"
                :alt="prod.name"
                class="h-full w-full object-cover transition duration-200 group-hover:scale-105"
              />
              <div
                v-else
                class="flex h-full w-full items-center justify-center text-2xl font-extrabold tracking-wide"
                :class="avatarColorClass(prod.name)"
              >
                {{ getInitials(prod.name) }}
              </div>
              <span
                v-if="cartQtyByProductId.get(prod.id)"
                class="absolute left-2 top-2 rounded-full bg-emerald-600 px-2 py-0.5 text-[10px] font-extrabold text-white shadow-sm"
              >
                {{ cartQtyByProductId.get(prod.id) }}x
              </span>
              <span
                v-if="prod.product_type === 'service' || prod.is_service"
                class="absolute right-2 top-2 rounded-md bg-sky-600/90 px-1.5 py-0.5 text-[10px] font-bold text-white shadow-sm"
              >
                Service
              </span>
            </div>

            <div class="flex flex-1 flex-col justify-between gap-2 p-2.5">
              <div class="line-clamp-2 text-xs font-bold leading-snug text-slate-900">
                {{ prod.name }}
              </div>

              <div class="flex items-end justify-between gap-1">
                <span class="text-sm font-extrabold text-emerald-700">
                  {{ formatCurrency(prod.sell_price) }}
                </span>
                <span
                  v-if="prod.product_type !== 'service' && prod.product_type !== 'normal' && !prod.is_service"
                  class="text-[10px] font-medium text-slate-500"
                >
                  Stok: {{ prod.stock }}
                </span>
              </div>
            </div>
          </button>
        </div>
      </div>

      <!-- Floating Bottom Cart Bar (Portrait / Mobile Moka-style) -->
      <div class="fixed inset-x-3 bottom-7 z-30 flex items-center justify-between gap-2 rounded-2xl border border-teal-200/90 bg-white/95 px-3.5 py-2.5 shadow-xl backdrop-blur lg:hidden">
        <button
          type="button"
          class="flex min-w-0 flex-1 items-center gap-2.5 text-left"
          @click="mobileCartOpen = true"
        >
          <span class="flex h-9 w-9 shrink-0 items-center justify-center rounded-lg bg-teal-50 text-teal-700">
            <svg class="h-5 w-5" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
              <path stroke-linecap="round" stroke-linejoin="round" d="M3 3h2l.4 2M7 13h10l4-8H5.4M7 13L5.4 5M7 13l-2.293 2.293c-.63.63-.184 1.707.707 1.707H17m0 0a2 2 0 100 4 2 2 0 000-4zm-8 2a2 2 0 11-4 0 2 2 0 014 0z" />
            </svg>
          </span>
          <div class="min-w-0">
            <div class="text-[11px] font-medium text-slate-500">
              {{ totalItemsCount }} item di keranjang
            </div>
            <div class="truncate text-base font-extrabold text-emerald-700">
              {{ formatCurrency(totalBelanja) }}
            </div>
          </div>
        </button>

        <div class="flex shrink-0 items-center gap-1.5">
          <button
            type="button"
            class="rounded-lg border border-teal-600 bg-teal-50 px-3 py-2 text-xs font-bold text-teal-900 hover:bg-teal-100"
            @click="mobileCartOpen = true"
          >
            Keranjang
          </button>
          <button
            type="button"
            :disabled="cart.length === 0"
            class="rounded-lg bg-emerald-600 px-3.5 py-2 text-xs font-extrabold text-white shadow-sm hover:bg-emerald-700 disabled:cursor-not-allowed disabled:opacity-50"
            @click="openPayModal"
          >
            Bayar
          </button>
        </div>
      </div>
    </div>

    <!-- Kanan: Keranjang & Aksi -->
    <div
      class="min-h-0 flex-1 flex-col overflow-hidden rounded-xl border border-slate-200 bg-white shadow-sm lg:col-span-5"
      :class="mobileCartOpen ? 'flex' : 'hidden lg:flex'"
    >
      <div class="flex shrink-0 items-center justify-between gap-2 border-b border-slate-200 bg-slate-50 px-3.5 py-2.5 sm:px-4">
        <div class="flex min-w-0 items-center gap-2">
          <button
            type="button"
            class="shrink-0 rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-xs font-bold text-slate-700 hover:bg-slate-100 lg:hidden"
            @click="mobileCartOpen = false"
          >
            ← Produk
          </button>
          <div class="min-w-0">
            <h2 class="text-sm font-bold text-slate-900">Keranjang</h2>
            <p class="truncate text-[11px] text-slate-500">
              {{ totalItemsCount }} item · Klik item untuk diskon/catatan
            </p>
          </div>
        </div>
        <div class="flex items-center gap-1.5">
          <button
            v-if="tauriDesktop && lastSaleReceipt && lastPrintFailed"
            type="button"
            :disabled="printingReceipt"
            class="rounded-md border border-amber-400 bg-amber-50 px-2.5 py-1.5 text-xs font-semibold text-amber-900 hover:bg-amber-100 disabled:opacity-60"
            @click="handleReprintLastReceipt"
          >
            {{ printingReceipt ? 'Mencetak...' : 'Cetak Ulang' }}
          </button>
          <button
            type="button"
            class="inline-flex items-center gap-1.5 rounded-md border border-slate-300 bg-white px-2.5 py-1.5 text-xs font-semibold text-slate-700 hover:bg-slate-100"
            @click="openHoldModal"
          >
            <svg class="h-3.5 w-3.5 text-teal-700" fill="none" viewBox="0 0 24 24" stroke="currentColor" stroke-width="2">
              <path stroke-linecap="round" stroke-linejoin="round" d="M9 5H7a2 2 0 00-2 2v12a2 2 0 002 2h10a2 2 0 002-2V7a2 2 0 00-2-2h-2M9 5a2 2 0 002 2h2a2 2 0 002-2M9 5a2 2 0 012-2h2a2 2 0 012 2m-6 7h6m-6 4h6" />
            </svg>
            <span>List Order</span>
            <span
              v-if="heldOrders.length > 0"
              class="rounded-full bg-teal-600 px-1.5 py-0.5 text-[10px] font-bold leading-none text-white"
            >
              {{ heldOrders.length }}
            </span>
          </button>
          <button
            v-if="cart.length > 0"
            type="button"
            class="rounded-md border border-red-200 bg-red-50 px-2.5 py-1.5 text-xs font-semibold text-red-700 hover:bg-red-100"
            @click="clearCart"
          >
            Kosongkan
          </button>
        </div>
      </div>

      <!-- Daftar Item Keranjang -->
      <div class="min-h-0 flex-1 divide-y divide-slate-100 overflow-y-auto">
        <div
          v-if="cart.length === 0"
          class="flex h-full items-center justify-center p-6 text-center text-xs text-slate-400"
        >
          Klik produk di sebelah kiri untuk menambahkan ke keranjang.
        </div>

        <div
          v-for="item in cart"
          :key="item.key"
          class="flex cursor-pointer items-center gap-2 px-3.5 py-2.5 hover:bg-slate-50"
          @click="openEditCartItem(item)"
        >
          <div class="min-w-0 flex-1">
            <div class="flex items-center gap-1.5">
              <span class="truncate text-xs font-bold text-slate-900">{{ item.name }}</span>
              <span
                v-if="item.isService"
                class="rounded bg-sky-100 px-1 py-0.5 text-[9px] font-semibold text-sky-800"
              >
                Service
              </span>
            </div>
            <div class="mt-0.5 flex flex-wrap items-center gap-x-2 text-[11px] text-slate-500">
              <span>{{ formatCurrency(item.price) }} / {{ item.unit }}</span>
              <span v-if="item.discountAmount > 0" class="font-semibold text-amber-700">
                Diskon -{{ formatCurrency(item.discountAmount) }}
              </span>
            </div>
            <div v-if="item.note" class="mt-0.5 truncate text-[11px] italic text-teal-700">
              Catatan: {{ item.note }}
            </div>
          </div>

          <!-- Tombol +/- Qty (stop propagation agar tidak membuka modal edit) -->
          <div class="flex shrink-0 items-center gap-1" @click.stop>
            <button
              type="button"
              class="flex h-8 w-8 items-center justify-center rounded-md border border-slate-300 bg-white text-sm font-bold text-slate-700 hover:bg-slate-100"
              @click="decrementCartItem(item)"
            >
              -
            </button>
            <span class="w-9 text-center text-xs font-bold text-slate-900">
              {{ item.qty }}
            </span>
            <button
              type="button"
              class="flex h-8 w-8 items-center justify-center rounded-md border border-slate-300 bg-white text-sm font-bold text-slate-700 hover:bg-slate-100"
              @click="incrementCartItem(item)"
            >
              +
            </button>
          </div>

          <div class="w-20 shrink-0 text-right">
            <div class="text-xs font-extrabold text-slate-900">
              {{ formatCurrency(itemLineTotal(item)) }}
            </div>
          </div>

          <button
            type="button"
            class="shrink-0 rounded p-1.5 text-xs font-bold text-slate-400 hover:bg-red-50 hover:text-red-600"
            title="Hapus item"
            @click.stop="removeCartItem(item.key)"
          >
            ×
          </button>
        </div>
      </div>

      <!-- Ringkasan Total & Tombol Bayar / Hold -->
      <div class="shrink-0 border-t border-slate-200 bg-slate-50 p-3.5">
        <div v-if="totalDiscount > 0" class="mb-1 flex items-center justify-between text-xs text-amber-700">
          <span>Total Potongan / Diskon</span>
          <span class="font-semibold">-{{ formatCurrency(totalDiscount) }}</span>
        </div>
        <div class="mb-3 flex items-baseline justify-between">
          <span class="text-sm font-bold text-slate-700">Total</span>
          <span class="text-2xl font-extrabold text-emerald-700">
            {{ formatCurrency(totalBelanja) }}
          </span>
        </div>

        <div class="grid grid-cols-12 gap-2">
          <button
            type="button"
            :disabled="cart.length === 0"
            class="col-span-3 rounded-lg border border-teal-600 bg-teal-50 py-3 text-xs font-bold text-teal-900 hover:bg-teal-100 disabled:cursor-not-allowed disabled:opacity-50"
            @click="quickSaveOrder"
          >
            Simpan (F4)
          </button>
          <button
            type="button"
            class="col-span-4 rounded-lg border border-slate-300 bg-white py-3 text-xs font-bold text-slate-800 hover:bg-slate-100"
            @click="openManualItemModal"
          >
            + Item Manual
          </button>
          <button
            type="button"
            :disabled="cart.length === 0"
            class="col-span-5 rounded-lg bg-emerald-600 py-3 text-sm font-extrabold text-white shadow-sm hover:bg-emerald-700 disabled:cursor-not-allowed disabled:opacity-50"
            @click="openPayModal"
          >
            Bayar (F8)
          </button>
        </div>
      </div>
    </div>

    <!-- Modal Ubah Qty, Diskon, dan Catatan Item -->
    <BaseModal v-model="editModalOpen" title="Ubah Item Keranjang" max-width="max-w-sm">
      <form class="space-y-3" @submit.prevent="saveEditCartItem">
        <div>
          <label for="qc-edit-qty" class="block text-xs font-semibold text-slate-700">
            Jumlah (Qty)
          </label>
          <input
            id="qc-edit-qty"
            ref="editQtyInput"
            v-model.number="editQty"
            type="number"
            min="0.01"
            step="any"
            required
            class="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2 text-right text-base font-bold text-slate-900"
          />
        </div>

        <div>
          <span class="block text-xs font-semibold text-slate-700">Diskon Item</span>
          <div class="mt-1 flex gap-2">
            <select
              v-model="editDiscountType"
              class="rounded-lg border border-slate-300 bg-white px-2.5 py-2 text-xs font-semibold text-slate-800"
            >
              <option value="rp">Rp</option>
              <option value="percent">%</option>
            </select>
            <input
              v-model.number="editDiscountValue"
              type="number"
              min="0"
              step="any"
              class="flex-1 rounded-lg border border-slate-300 px-3 py-2 text-right text-sm font-semibold text-slate-900"
            />
          </div>
        </div>

        <div>
          <label for="qc-edit-note" class="block text-xs font-semibold text-slate-700">
            Catatan (Opsional)
          </label>
          <input
            id="qc-edit-note"
            v-model="editNote"
            type="text"
            placeholder="Misal: kurang gula, tanpa es"
            class="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-lg border border-slate-300 bg-white px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-100"
            @click="editModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            class="rounded-lg bg-teal-700 px-4 py-2 text-xs font-semibold text-white hover:bg-teal-800"
          >
            Simpan (Enter)
          </button>
        </div>
      </form>
    </BaseModal>

    <!-- Modal Pembayaran Kasir Cepat -->
    <BaseModal v-model="payModalOpen" title="Pembayaran" max-width="max-w-md">
      <form class="space-y-4" @submit.prevent="submitQuickPayment">
        <div class="rounded-xl border border-emerald-200 bg-emerald-50 px-4 py-3 text-center">
          <div class="text-xs font-semibold uppercase tracking-wide text-emerald-800">
            Total Belanja
          </div>
          <div class="mt-0.5 text-3xl font-extrabold text-emerald-700">
            {{ formatCurrency(totalBelanja) }}
          </div>
        </div>

        <!-- Pilih Metode Pembayaran -->
        <div>
          <span class="mb-1.5 block text-xs font-semibold text-slate-700">Metode Bayar</span>
          <div class="grid grid-cols-3 gap-2">
            <button
              v-for="m in paymentMethods"
              :key="m.code"
              type="button"
              class="rounded-lg border px-3 py-2.5 text-xs font-bold transition"
              :class="
                selectedPaymentMethodCode === m.code
                  ? 'border-teal-700 bg-teal-700 text-white shadow-sm'
                  : 'border-slate-300 bg-white text-slate-700 hover:bg-slate-50'
              "
              @click="selectPaymentMethod(m.code)"
            >
              {{ m.name }}
            </button>
          </div>
        </div>

        <!-- Input Tunai + Uang Pas + Pecahan Cepat -->
        <div v-if="isCashPayment" class="space-y-2.5">
          <div>
            <label for="qc-paid-input" class="block text-xs font-semibold text-slate-700">
              Uang Dibayar (Rp)
            </label>
            <input
              id="qc-paid-input"
              ref="payInput"
              v-model.number="paidAmount"
              type="number"
              min="0"
              step="100"
              required
              class="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2.5 text-right text-2xl font-extrabold text-slate-900"
            />
            <div class="mt-1.5 flex items-center justify-between rounded-md bg-teal-50 px-3 py-1 text-xs">
              <span class="text-teal-800">Nominal dibayar:</span>
              <span class="font-bold text-teal-900">{{ formatCurrency(Number(paidAmount) || 0) }}</span>
            </div>
          </div>

          <div class="flex flex-wrap gap-1.5">
            <button
              type="button"
              class="rounded-lg border border-emerald-600 bg-emerald-50 px-3 py-2 text-xs font-bold text-emerald-800 hover:bg-emerald-100"
              @click="paidAmount = totalBelanja"
            >
              Uang Pas
            </button>
            <button
              v-for="denom in quickDenominations"
              :key="denom"
              type="button"
              class="rounded-lg border border-slate-300 bg-white px-3 py-2 text-xs font-semibold text-slate-800 hover:bg-slate-100"
              @click="paidAmount = denom"
            >
              {{ formatCurrency(denom) }}
            </button>
          </div>

          <div class="flex items-center justify-between rounded-lg bg-slate-100 px-3.5 py-2.5">
            <span class="text-xs font-semibold text-slate-600">Kembalian</span>
            <span
              class="text-lg font-extrabold"
              :class="Number(paidAmount || 0) < totalBelanja ? 'text-red-600' : 'text-emerald-700'"
            >
              {{ formatCurrency(changeAmount) }}
            </span>
          </div>
        </div>

        <!-- Referensi Non-Tunai -->
        <div v-else>
          <label for="qc-pay-ref" class="block text-xs font-semibold text-slate-700">
            Catatan / Nomor Referensi (Opsional)
          </label>
          <input
            id="qc-pay-ref"
            ref="paymentRefInput"
            v-model="paymentReference"
            type="text"
            placeholder="Misal: 4 digit terakhir / nama pengirim"
            class="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div class="flex justify-end gap-2 border-t border-slate-100 pt-3">
          <button
            type="button"
            class="rounded-lg border border-slate-300 bg-white px-4 py-2.5 text-xs font-semibold text-slate-700 hover:bg-slate-100"
            @click="payModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="paying"
            class="rounded-lg bg-emerald-600 px-5 py-2.5 text-xs font-extrabold text-white hover:bg-emerald-700 disabled:opacity-60"
          >
            {{ paying ? 'Menyimpan...' : 'Konfirmasi & Cetak (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>

    <Receipt58mmModal
      v-model="receiptModalOpen"
      :receipt="lastSaleReceipt"
      :silent-print="tauriDesktop"
      :printing="printingReceipt"
      :print-failed="lastPrintFailed"
      @reprint="handleReprintLastReceipt"
    />

    <!-- Modal List Order -->
    <BaseModal v-model="holdModalOpen" title="List Order" max-width="max-w-md">
      <div class="space-y-4">
        <div>
          <h3 class="mb-2 text-xs font-bold uppercase tracking-wide text-slate-500">
            Daftar List Order ({{ heldOrders.length }})
          </h3>
          <div
            v-if="heldOrders.length === 0"
            class="rounded-lg border border-dashed border-slate-300 py-6 text-center text-xs text-slate-500"
          >
            Belum ada pesanan tersimpan di List Order.
          </div>
          <div v-else class="max-h-64 space-y-2 overflow-y-auto">
            <div
              v-for="order in heldOrders"
              :key="order.id"
              class="flex items-center justify-between gap-2 rounded-lg border border-slate-200 bg-white p-3"
            >
              <div class="min-w-0 flex-1">
                <div class="truncate text-xs font-bold text-slate-900">{{ order.label }}</div>
                <div class="text-[11px] text-slate-500">
                  {{ order.items.length }} item · {{ formatCurrency(order.total) }} ·
                  {{ new Date(order.createdAt).toLocaleTimeString('id-ID', { hour: '2-digit', minute: '2-digit' }) }}
                </div>
              </div>
              <div class="flex shrink-0 items-center gap-1.5">
                <button
                  type="button"
                  class="rounded-md bg-emerald-600 px-3 py-1.5 text-xs font-semibold text-white hover:bg-emerald-700"
                  @click="restoreHeldOrder(order)"
                >
                  Buka
                </button>
                <button
                  type="button"
                  class="rounded-md border border-red-200 bg-red-50 px-2.5 py-1.5 text-xs font-semibold text-red-700 hover:bg-red-100"
                  @click="requestDeleteHeldOrder(order)"
                >
                  Hapus
                </button>
              </div>
            </div>
          </div>
        </div>

        <div class="flex justify-end border-t border-slate-100 pt-2">
          <button
            type="button"
            class="rounded-lg border border-slate-300 bg-white px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-100"
            @click="holdModalOpen = false"
          >
            Tutup (Esc)
          </button>
        </div>
      </div>
    </BaseModal>

    <!-- Modal Tambah Item Manual -->
    <BaseModal v-model="manualModalOpen" title="Tambah Item / Jasa Manual" max-width="max-w-sm">
      <form class="space-y-3" @submit.prevent="addManualItemToCart">
        <div>
          <label for="qc-manual-name" class="block text-xs font-semibold text-slate-700">
            Nama Barang / Jasa <span class="text-red-600">*</span>
          </label>
          <input
            id="qc-manual-name"
            ref="manualNameInput"
            v-model="manualName"
            type="text"
            required
            placeholder="Misal: Jasa Tambal Ban / Es Batu"
            class="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div class="grid grid-cols-2 gap-3">
          <div>
            <label for="qc-manual-price" class="block text-xs font-semibold text-slate-700">
              Harga (Rp) <span class="text-red-600">*</span>
            </label>
            <input
              id="qc-manual-price"
              v-model.number="manualPrice"
              type="number"
              min="0"
              step="100"
              required
              class="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2 text-right text-sm font-bold text-slate-900"
            />
            <div class="mt-1 text-right text-[11px] font-semibold text-teal-700">
              {{ formatCurrency(Number(manualPrice) || 0) }}
            </div>
          </div>
          <div>
            <label for="qc-manual-qty" class="block text-xs font-semibold text-slate-700">
              Qty
            </label>
            <input
              id="qc-manual-qty"
              v-model.number="manualQty"
              type="number"
              min="0.01"
              step="any"
              required
              class="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2 text-right text-sm font-bold text-slate-900"
            />
          </div>
        </div>

        <div>
          <label for="qc-manual-note" class="block text-xs font-semibold text-slate-700">
            Catatan (Opsional)
          </label>
          <input
            id="qc-manual-note"
            v-model="manualNote"
            type="text"
            placeholder="Keterangan tambahan"
            class="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-lg border border-slate-300 bg-white px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-100"
            @click="manualModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            class="rounded-lg bg-teal-700 px-4 py-2 text-xs font-semibold text-white hover:bg-teal-800"
          >
            Tambah (Enter)
          </button>
        </div>
      </form>
    </BaseModal>

    <!-- Modal PIN Hapus List Order -->
    <BaseModal v-model="deleteOrderPinModalOpen" title="Konfirmasi Hapus Order" max-width="max-w-sm">
      <form class="space-y-3" @submit.prevent="confirmDeleteHeldOrder">
        <p class="text-xs text-slate-600">
          Masukkan <strong>PIN Admin</strong> untuk menghapus pesanan
          <strong>{{ pendingDeleteOrder?.label }}</strong>
          ({{ formatCurrency(pendingDeleteOrder?.total ?? 0) }}).
        </p>

        <div
          v-if="deleteOrderPinError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ deleteOrderPinError }}
        </div>

        <div>
          <label for="qc-delete-order-pin" class="block text-xs font-semibold text-slate-700">
            PIN Admin <span class="text-red-600">*</span>
          </label>
          <input
            id="qc-delete-order-pin"
            v-model="deleteOrderPinInput"
            data-autofocus
            type="password"
            inputmode="numeric"
            autocomplete="off"
            placeholder="Masukkan PIN Admin"
            class="mt-1 w-full rounded-lg border border-slate-300 px-3 py-2 text-center text-lg font-bold tracking-widest text-slate-900"
          />
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-lg border border-slate-300 bg-white px-4 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-100"
            @click="deleteOrderPinModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="verifyingDeleteOrderPin"
            class="rounded-lg bg-red-600 px-4 py-2 text-xs font-semibold text-white hover:bg-red-700 disabled:opacity-60"
          >
            {{ verifyingDeleteOrderPin ? 'Memverifikasi...' : 'Hapus Order (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>
  </section>
</template>

