<script setup lang="ts">
import { computed, nextTick, onMounted, onUnmounted, ref, watch } from 'vue'
import BaseModal from '@/components/BaseModal.vue'
import Receipt58mmModal from '@/components/Receipt58mmModal.vue'
import { useKeyboardShortcuts } from '@/composables/useKeyboardShortcuts'
import { useOnlineStatus } from '@/composables/useOnlineStatus'
import { useToast } from '@/composables/useToast'
import {
  ensureOfflineStorageReady,
  ensureOutletCacheIsolation,
  getMetaValue,
  nextLocalReceiptNumber,
  offlineDb,
  setMetaValue,
} from '@/lib/offlineDb'
import { putPendingSale } from '@/lib/pendingSalesDb'
import { supabase } from '@/lib/supabase'
import { useAuthStore } from '@/stores/auth'
import { useMasterSyncStore } from '@/stores/masterSync'
import { useOutletStore } from '@/stores/outlet'
import { useSyncStore } from '@/stores/sync'
import { parseOnlyQtyCommand, parseQtyAndKeyword } from '@/utils/qtyPrefix'
import type { ReceiptPayload } from '@/utils/receiptFormatter'
import { isTauriRuntime, printReceiptSilent } from '@/utils/tauriPrinter'
import type { Product } from '@/types/product'
import type { Customer, MembershipSettings } from '@/types/customer'
import type {
  CashierSession,
  PaymentMethod,
  ReceiptData,
  SaleItemRecord,
  SaleRecord,
} from '@/types/sale'
import type { PendingSaleItem } from '@/types/sync'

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
  buyPrice: number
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
const storageBlockedError = ref('')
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

// Modal Riwayat Transaksi Tanggal Aktif (F7)
const historyModalOpen = ref(false)
const historySales = ref<SaleRecord[]>([])
const loadingHistory = ref(false)
const historyError = ref('')
const historySelectedIndex = ref(0)
const historyRowRefs = ref<HTMLTableRowElement[]>([])
const voidingSaleId = ref('')

// Modal PIN Admin / Hapus Sebagian Qty untuk transaksi atau item
const adminPinModalOpen = ref(false)
const pendingVoidSale = ref<SaleRecord | null>(null)
const pendingVoidItem = ref<SaleItemRecord | null>(null)
const voidItemQty = ref(1)
const adminPinInput = ref('')
const voidAdminPinEl = ref<HTMLInputElement | null>(null)
const adminPinError = ref('')
const verifyingAdminPin = ref(false)

// Modal Detail Transaksi (Enter di Riwayat F7)
const saleDetailModalOpen = ref(false)
const detailSale = ref<SaleRecord | null>(null)
const detailItemIndex = ref(0)
const detailItemRowRefs = ref<HTMLTableRowElement[]>([])
const detailError = ref('')
const deletingDetailItemId = ref('')

const requestId = ref(crypto.randomUUID())
const cart = ref<CartItem[]>([])
const selectedCartIndex = ref(0)
const cartRowRefs = ref<HTMLTableRowElement[]>([])
const pendingQty = ref(1)

const scanQuery = ref('')
// Modal Pencarian Nama Barang (F4)
const nameSearchModalOpen = ref(false)
const nameSearchQuery = ref('')
const nameSearchResults = ref<Product[]>([])
const nameSearchIndex = ref(0)
const nameSearchRowRefs = ref<HTMLTableRowElement[]>([])
const searchingByName = ref(false)
let nameSearchTimer: ReturnType<typeof setTimeout> | null = null
const scanInput = ref<HTMLInputElement | null>(null)
const qtyRefs = ref<HTMLInputElement[]>([])
let searchTimer: ReturnType<typeof setTimeout> | null = null

const pageError = ref('')
const lastSaleSuccess = ref<SaleSuccessInfo | null>(null)
const lastSaleReceipt = ref<ReceiptData | null>(null)
const receiptModalOpen = ref(false)
const printingReceipt = ref(false)
const lastPrintFailed = ref(false)
const tauriDesktop = isTauriRuntime()
const authStore = useAuthStore()
const outletStore = useOutletStore()
const masterSyncStore = useMasterSyncStore()
const syncStore = useSyncStore()
const { isOnline } = useOnlineStatus()
const { showToast } = useToast()

watch(pageError, (msg) => {
  if (msg) {
    showToast(msg, 'error')
    pageError.value = ''
  }
})

watch(lastSaleSuccess, (info) => {
  if (info) {
    showToast(
      `Transaksi ${info.number} berhasil! Kembalian: ${formatCurrency(info.change)}`,
      'success',
      5000
    )
  }
})

// Modal pembayaran (F9)
const payModalOpen = ref(false)
const paidAmount = ref(0)
const payInput = ref<HTMLInputElement | null>(null)
const paymentRefInput = ref<HTMLInputElement | null>(null)

const DEFAULT_PAYMENT_METHODS: PaymentMethod[] = [
  {
    id: 'default-tunai',
    code: 'tunai',
    name: 'Tunai',
    kind: 'tunai',
    is_active: true,
    sort_order: 1,
    account_id: null,
    created_at: '',
  },
  {
    id: 'default-qris',
    code: 'qris',
    name: 'QRIS',
    kind: 'digital',
    is_active: true,
    sort_order: 2,
    account_id: null,
    created_at: '',
  },
  {
    id: 'default-transfer',
    code: 'transfer',
    name: 'Transfer Bank',
    kind: 'bank',
    is_active: true,
    sort_order: 3,
    account_id: null,
    created_at: '',
  },
]

const paymentMethods = ref<PaymentMethod[]>([...DEFAULT_PAYMENT_METHODS])
const selectedPaymentMethodCode = ref<string>('tunai')
const paymentReference = ref('')

const activePaymentMethods = computed(() => {
  const list = paymentMethods.value.filter((m) => m.is_active)
  return list.length > 0 ? list : DEFAULT_PAYMENT_METHODS
})

const activePaymentMethod = computed(
  () =>
    activePaymentMethods.value.find((m) => m.code === selectedPaymentMethodCode.value) ??
    activePaymentMethods.value[0]
)

const isCashPayment = computed(() => activePaymentMethod.value.kind === 'tunai')

function paymentMethodLabel(code?: string): string {
  const found = paymentMethods.value.find((m) => m.code === (code || 'tunai'))
  if (found) return found.name
  if (code === 'qris') return 'QRIS'
  if (code === 'transfer') return 'Transfer Bank'
  return 'Tunai'
}

async function loadLocalPaymentMethods() {
  try {
    const localMethods = await offlineDb.payment_methods.orderBy('sort_order').toArray()
    if (localMethods.length > 0) {
      paymentMethods.value = localMethods
    }
  } catch {
    // Gunakan default jika Dexie belum punya data
  }
}

// Pelanggan & Membership
const customersList = ref<Customer[]>([])
const selectedCustomer = ref<Customer | null>(null)
const membershipSettings = ref<MembershipSettings>({
  member_discount_percent: 0,
  points_earn_per_amount: 0,
  points_redeem_value: 0,
})
const pointsToRedeemInput = ref(0)
const customerModalOpen = ref(false)
const customerSearchQuery = ref('')
const customerSearchInput = ref<HTMLInputElement | null>(null)
const customerHighlightIndex = ref(0)
const memberPromptModalOpen = ref(false)
const memberPromptGeneralBtn = ref<HTMLButtonElement | null>(null)

async function loadCustomersAndMembershipSettings() {
  try {
    const localCusts = await offlineDb.customers.toArray()
    customersList.value = localCusts.filter((c) => c.is_active)
    const savedSettings = await getMetaValue<MembershipSettings>('membership_settings', {
      member_discount_percent: 0,
      points_earn_per_amount: 0,
      points_redeem_value: 0,
    })
    membershipSettings.value = {
      member_discount_percent: Number(savedSettings.member_discount_percent ?? 0),
      points_earn_per_amount: Number(savedSettings.points_earn_per_amount ?? 0),
      points_redeem_value: Number(savedSettings.points_redeem_value ?? 0),
    }
  } catch {
    // Abaikan jika Dexie belum siap
  }

  if (isOnline.value) {
    try {
      const [custRes, settRes] = await Promise.all([
        supabase
          .from('customers')
          .select('id, member_code, name, phone, address, is_member, points_balance, is_active, created_at, updated_at')
          .eq('is_active', true)
          .order('name', { ascending: true }),
        supabase
          .from('app_settings')
          .select('member_discount_percent, points_earn_per_amount, points_redeem_value')
          .limit(1)
          .maybeSingle(),
      ])
      if (!custRes.error && custRes.data) {
        const rows = (custRes.data as any[]).map((r) => ({
          ...r,
          points_balance: Number(r.points_balance ?? 0),
        })) as Customer[]
        customersList.value = rows
      }
      if (!settRes.error && settRes.data) {
        const s = settRes.data as {
          member_discount_percent?: number
          points_earn_per_amount?: number
          points_redeem_value?: number
        }
        const parsed: MembershipSettings = {
          member_discount_percent: Number(s.member_discount_percent ?? 0),
          points_earn_per_amount: Number(s.points_earn_per_amount ?? 0),
          points_redeem_value: Number(s.points_redeem_value ?? 0),
        }
        membershipSettings.value = parsed
        await setMetaValue('membership_settings', parsed).catch(() => {})
      }
    } catch {
      // Gunakan data lokal jika fetch online gagal
    }
  }
}

const filteredCustomers = computed(() => {
  const q = customerSearchQuery.value.trim().toLowerCase()
  const list = customersList.value.filter((c) => {
    if (!q) return true
    return (
      c.name.toLowerCase().includes(q) ||
      (c.phone ?? '').toLowerCase().includes(q) ||
      (c.member_code ?? '').toLowerCase().includes(q)
    )
  })
  return [...list]
    .sort((a, b) => {
      if (a.is_member !== b.is_member) return a.is_member ? -1 : 1
      return a.name.localeCompare(b.name, 'id')
    })
    .slice(0, 50)
})

watch(filteredCustomers, () => {
  customerHighlightIndex.value = 0
})

function openMemberPromptIfReady() {
  if (
    activeSession.value &&
    !isStaleSession.value &&
    cart.value.length === 0 &&
    !selectedCustomer.value &&
    !payModalOpen.value &&
    !receiptModalOpen.value &&
    !customerModalOpen.value
  ) {
    memberPromptModalOpen.value = true
    nextTick(() => {
      memberPromptGeneralBtn.value?.focus()
    })
  }
}

function chooseGeneralCustomer() {
  selectedCustomer.value = null
  pointsToRedeemInput.value = 0
  memberPromptModalOpen.value = false
  nextTick(() => {
    focusScanInput()
  })
}

function chooseMemberFromPrompt() {
  memberPromptModalOpen.value = false
  openCustomerModal()
}

function handleMemberPromptKeyDown(event: KeyboardEvent) {
  const k = event.key.toLowerCase()
  if (k === 'm' || k === 'y' || k === '2') {
    event.preventDefault()
    chooseMemberFromPrompt()
  } else if (k === 't' || k === 'n' || k === '1') {
    event.preventDefault()
    chooseGeneralCustomer()
  }
}

function openCustomerModal() {
  customerSearchQuery.value = ''
  customerHighlightIndex.value = 0
  customerModalOpen.value = true
  nextTick(() => {
    customerSearchInput.value?.focus()
  })
}

function selectCustomer(cust: Customer | null) {
  selectedCustomer.value = cust
  pointsToRedeemInput.value = 0
  customerModalOpen.value = false
  nextTick(() => {
    focusScanInput()
  })
}

function handleCustomerModalKeyDown(event: KeyboardEvent) {
  const items = filteredCustomers.value
  if (event.key === 'ArrowDown') {
    event.preventDefault()
    if (items.length > 0) {
      customerHighlightIndex.value = Math.min(items.length - 1, customerHighlightIndex.value + 1)
    }
  } else if (event.key === 'ArrowUp') {
    event.preventDefault()
    if (items.length > 0) {
      customerHighlightIndex.value = Math.max(0, customerHighlightIndex.value - 1)
    }
  } else if (event.key === 'Enter') {
    event.preventDefault()
    const picked = items[customerHighlightIndex.value]
    if (picked) {
      selectCustomer(picked)
    }
  }
}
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
    editSessionModalOpen.value ||
    historyModalOpen.value ||
    saleDetailModalOpen.value ||
    adminPinModalOpen.value ||
    nameSearchModalOpen.value ||
    customerModalOpen.value ||
    memberPromptModalOpen.value
)

const isStaleSession = computed(
  () => Boolean(activeSession.value && activeSession.value.transaction_date !== getMakassarToday())
)

const subtotalBelanja = computed(() =>
  cart.value.reduce((sum, item) => sum + Number(item.qty || 0) * item.unitPrice, 0)
)

const memberDiscountAmount = computed(() => {
  if (!selectedCustomer.value?.is_member) return 0
  const pct = Number(membershipSettings.value.member_discount_percent || 0)
  if (pct <= 0) return 0
  return Math.round((subtotalBelanja.value * pct) / 100)
})

const afterMemberDiscount = computed(() =>
  Math.max(0, subtotalBelanja.value - memberDiscountAmount.value)
)

const maxRedeemablePoints = computed(() => {
  if (!selectedCustomer.value?.is_member) return 0
  const valPerPt = Number(membershipSettings.value.points_redeem_value || 0)
  if (valPerPt <= 0) return 0
  const balance = Math.max(0, Math.floor(Number(selectedCustomer.value.points_balance || 0)))
  const maxByTotal = Math.floor(afterMemberDiscount.value / valPerPt)
  return Math.min(balance, maxByTotal)
})

const effectivePointsRedeemed = computed(() => {
  if (!selectedCustomer.value?.is_member) return 0
  const raw = Math.floor(Number(pointsToRedeemInput.value || 0))
  if (Number.isNaN(raw) || raw <= 0) return 0
  return Math.min(raw, maxRedeemablePoints.value)
})

const pointsDiscountAmount = computed(
  () => effectivePointsRedeemed.value * Number(membershipSettings.value.points_redeem_value || 0)
)

const totalBelanja = computed(() =>
  Math.max(0, afterMemberDiscount.value - pointsDiscountAmount.value)
)

const estimatedPointsEarned = computed(() => {
  if (!selectedCustomer.value?.is_member) return 0
  const per = Number(membershipSettings.value.points_earn_per_amount || 0)
  if (per <= 0) return 0
  return Math.floor(totalBelanja.value / per)
})

watch(totalBelanja, (val) => {
  if (payModalOpen.value && !isCashPayment.value) {
    paidAmount.value = val
  }
})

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

function setCartRowRef(el: unknown, index: number) {
  if (el instanceof HTMLTableRowElement) {
    cartRowRefs.value[index] = el
  }
}

async function scrollCartRowIntoView(idx: number) {
  if (idx < 0 || idx >= cart.value.length) return
  await nextTick()
  cartRowRefs.value[idx]?.scrollIntoView({ block: 'nearest' })
}

watch(selectedCartIndex, (idx) => {
  scrollCartRowIntoView(idx)
})

async function fetchSessionSalesTotal() {
  if (!activeSession.value) {
    sessionSalesTotal.value = 0
    return
  }
  const { data, error } = await supabase
    .from('sales')
    .select('total')
    .eq('session_id', activeSession.value.id)
    .eq('status', 'completed')

  if (!error) {
    sessionSalesTotal.value = (data ?? []).reduce((sum, row) => sum + Number(row.total), 0)
  }
}

const ACTIVE_SESSION_META_KEY = 'active_cashier_session'

async function fetchActiveSession() {
  loadingSession.value = true
  openError.value = ''
  try {
    if (!isOnline.value) {
      const cached = await getMetaValue<CashierSession | null>(ACTIVE_SESSION_META_KEY, null)
      if (cached) {
        activeSession.value = cached
        sessionSalesTotal.value = syncStore.records
          .filter((r) => r.occurred_at.slice(0, 10) === cached.transaction_date)
          .reduce((sum, r) => sum + Number(r.total || 0), 0)
        await focusScanInput()
        return
      }
      activeSession.value = null
      openDate.value = getMakassarToday()
      openCash.value = 0
      await nextTick()
      openCashInput.value?.focus()
      openCashInput.value?.select()
      return
    }

    const { data, error } = await supabase
      .from('cashier_sessions')
      .select('id, user_id, transaction_date, opening_cash, closing_cash, status, opened_at, closed_at')
      .eq('status', 'open')
      .order('opened_at', { ascending: false })
      .limit(1)
      .maybeSingle()

    if (error) {
      const cached = await getMetaValue<CashierSession | null>(ACTIVE_SESSION_META_KEY, null)
      if (cached) {
        activeSession.value = cached
        await focusScanInput()
        return
      }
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
      await setMetaValue(ACTIVE_SESSION_META_KEY, activeSession.value)
      await fetchSessionSalesTotal()
      await focusScanInput()
      openMemberPromptIfReady()
    } else {
      await setMetaValue(ACTIVE_SESSION_META_KEY, null)
      activeSession.value = null
      openDate.value = getMakassarToday()
      openCash.value = 0
      await nextTick()
      openCashInput.value?.focus()
      openCashInput.value?.select()
    }
  } catch {
    const cached = await getMetaValue<CashierSession | null>(ACTIVE_SESSION_META_KEY, null)
    if (cached) {
      activeSession.value = cached
      await focusScanInput()
      openMemberPromptIfReady()
      return
    }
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
    if (!isOnline.value) {
      const localSession: CashierSession = {
        id: `offline-${crypto.randomUUID()}`,
        user_id: authStore.user?.id ?? 'offline',
        transaction_date: openDate.value,
        opening_cash: cash,
        closing_cash: null,
        status: 'open',
        opened_at: new Date().toISOString(),
        closed_at: null,
      }
      activeSession.value = localSession
      await setMetaValue(ACTIVE_SESSION_META_KEY, localSession)
      sessionSalesTotal.value = 0
      await focusScanInput()
      openMemberPromptIfReady()
      return
    }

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

    const plainSession: CashierSession = {
      ...data,
      opening_cash: Number(data.opening_cash),
      closing_cash: null,
    }
    activeSession.value = plainSession
    await setMetaValue(ACTIVE_SESSION_META_KEY, plainSession)
    sessionSalesTotal.value = 0
    await focusScanInput()
    openMemberPromptIfReady()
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
    const isLocalOnlySession = activeSession.value.id.startsWith('offline-')
    if (isOnline.value && !isLocalOnlySession) {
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
    }

    closeModalOpen.value = false
    activeSession.value = null
    await setMetaValue(ACTIVE_SESSION_META_KEY, null)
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
    await setMetaValue(ACTIVE_SESSION_META_KEY, activeSession.value)
    editSessionModalOpen.value = false
    await focusScanInput()
  } catch {
    editSessionError.value = 'Gagal terhubung ke server.'
  } finally {
    savingEditSession.value = false
  }
}

function addDaysToYmd(ymd: string, days: number): string {
  const [y, m, d] = ymd.split('-').map(Number)
  const dt = new Date(Date.UTC(y, m - 1, d + days))
  return dt.toISOString().slice(0, 10)
}

function formatDateTime(iso: string): string {
  return new Date(iso).toLocaleTimeString('id-ID', {
    hour: '2-digit',
    minute: '2-digit',
  })
}

function getLocalMakassarDate(iso: string): string {
  const dt = new Date(iso)
  if (Number.isNaN(dt.getTime())) return iso.slice(0, 10)
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Makassar',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).format(dt)
}

async function getLocalHistorySales(txDate: string): Promise<SaleRecord[]> {
  const pendingRows = await offlineDb.pending_sales.toArray()
  const localRecords: SaleRecord[] = pendingRows
    .filter((r) => getLocalMakassarDate(r.occurred_at) === txDate && r.status !== 'synced')
    .map((r) => ({
      id: `local-${r.client_request_id}`,
      number: r.local_number,
      total: Number(r.total),
      paid: Number(r.paid),
      change: Number(r.change),
      payment_method_code: r.payment_method_code || 'tunai',
      payment_reference: r.payment_reference || '',
      status: 'completed' as const,
      void_reason: '',
      voided_at: null,
      created_at: r.occurred_at,
      sale_items: r.items.map((it, idx) => ({
        id: `local-item-${r.client_request_id}-${idx}`,
        product_id: it.product_id,
        qty: Number(it.qty),
        price: Number(it.price),
        buy_price: Number(it.buy_price),
        products: {
          code: '',
          name: it.product_name ?? 'Produk',
          unit: it.unit_label ?? 'pcs',
        },
      })),
    }))

  const cachedOnline = await getMetaValue<SaleRecord[]>(`history_cache_${txDate}`, [])
  const combined = [...localRecords, ...cachedOnline]
  combined.sort((a, b) => b.created_at.localeCompare(a.created_at))
  return combined
}

async function fetchSessionHistory() {
  if (!activeSession.value) return
  loadingHistory.value = true
  historyError.value = ''

  const txDate = activeSession.value.transaction_date
  const startIso = `${txDate}T00:00:00+08:00`
  const endIso = `${addDaysToYmd(txDate, 1)}T00:00:00+08:00`

  try {
    if (!isOnline.value) {
      historySales.value = await getLocalHistorySales(txDate)
      historySelectedIndex.value = historySales.value.length > 0 ? 0 : -1
      return
    }

    const { data, error } = await supabase
      .from('sales')
      .select(
        'id, number, total, paid, change, payment_method_code, payment_reference, status, void_reason, voided_at, created_at, sale_items(id, product_id, qty, price, buy_price, products(code, name, unit))'
      )
      .or(
        `transaction_date.eq.${txDate},and(transaction_date.is.null,created_at.gte.${startIso},created_at.lt.${endIso})`
      )
      .order('created_at', { ascending: false })
      .limit(100)

    if (error) {
      historySales.value = await getLocalHistorySales(txDate)
      historySelectedIndex.value = historySales.value.length > 0 ? 0 : -1
      if (historySales.value.length === 0) {
        historyError.value = 'Gagal memuat riwayat transaksi.'
      }
      return
    }

    const serverSales: SaleRecord[] = (data ?? []).map((row) => ({
      ...row,
      total: Number(row.total),
      paid: Number(row.paid),
      change: Number(row.change),
      sale_items: (row.sale_items ?? []).map((item) => ({
        ...item,
        qty: Number(item.qty),
        price: Number(item.price),
        buy_price: Number(item.buy_price),
        products: Array.isArray(item.products) ? item.products[0] ?? null : item.products,
      })),
    }))
    await setMetaValue(`history_cache_${txDate}`, serverSales)

    // Gabungkan dengan transaksi lokal yang belum tersinkron agar tetap tampil di Riwayat hari ini
    const localOnly = (await getLocalHistorySales(txDate)).filter((r) =>
      r.id.startsWith('local-')
    )
    historySales.value = [...localOnly, ...serverSales]
    historySelectedIndex.value = historySales.value.length > 0 ? 0 : -1
  } catch {
    historySales.value = await getLocalHistorySales(txDate)
    historySelectedIndex.value = historySales.value.length > 0 ? 0 : -1
  } finally {
    loadingHistory.value = false
  }
}

async function openHistoryModal() {
  if (!activeSession.value) return
  historyModalOpen.value = true
  await fetchSessionHistory()
}

function openSaleDetailModal(sale: SaleRecord) {
  detailSale.value = sale
  detailItemIndex.value = (sale.sale_items?.length ?? 0) > 0 ? 0 : -1
  detailError.value = ''
  saleDetailModalOpen.value = true
}

function buildReceiptPayload(receipt: ReceiptData, isReprint = false): ReceiptPayload {
  return {
    storeName: outletStore.profile.name || 'Kasir Warung',
    storeAddress: outletStore.profile.address || '',
    storePhone: outletStore.profile.phone || '',
    storeLogoUrl: outletStore.profile.logo_url || '',
    number: receipt.number,
    createdAt: receipt.createdAt,
    paymentMethodName: receipt.paymentMethodName || paymentMethodLabel(receipt.paymentMethodCode),
    paymentReference: receipt.paymentReference || '',
    items: receipt.items.map((item) => ({
      name: item.name,
      qty: item.qty,
      unit: item.unit,
      price: item.price,
      subtotal: item.subtotal,
    })),
    total: receipt.total,
    paid: receipt.paid,
    change: receipt.change,
    isReprint,
  }
}

async function trySilentPrintReceipt(receipt: ReceiptData, isReprint = false): Promise<boolean> {
  if (printingReceipt.value) return false
  printingReceipt.value = true
  try {
    await printReceiptSilent(buildReceiptPayload(receipt, isReprint))
    lastPrintFailed.value = false
    if (isReprint) {
      receiptModalOpen.value = false
      showToast('Struk berhasil dicetak ulang.', 'success')
    }
    return true
  } catch (err) {
    lastPrintFailed.value = true
    const msg =
      err instanceof Error ? err.message : 'Gagal mencetak struk ke printer.'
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

function reprintFromHistory(sale: SaleRecord) {
  lastSaleReceipt.value = {
    number: sale.number,
    createdAt: sale.created_at,
    status: sale.status,
    voidReason: sale.void_reason,
    total: sale.total,
    paid: sale.paid,
    change: sale.change,
    paymentMethodCode: sale.payment_method_code || 'tunai',
    paymentMethodName: paymentMethodLabel(sale.payment_method_code),
    paymentReference: sale.payment_reference || '',
    items: (sale.sale_items ?? []).map((item) => ({
      name: item.products?.name ?? 'Produk',
      qty: item.qty,
      unit: item.products?.unit ?? 'pcs',
      price: item.price,
      subtotal: Number((item.qty * item.price).toFixed(2)),
    })),
  }
  saleDetailModalOpen.value = false
  historyModalOpen.value = false
  nextTick(async () => {
    if (tauriDesktop && lastSaleReceipt.value) {
      await trySilentPrintReceipt(lastSaleReceipt.value, true)
    } else {
      receiptModalOpen.value = true
    }
  })
}

async function executeVoidSaleFromHistory(sale: SaleRecord) {
  if (sale.status === 'void' || voidingSaleId.value) return
  voidingSaleId.value = sale.id
  historyError.value = ''

  try {
    const { error } = await supabase.rpc('void_sale', {
      p_sale_id: sale.id,
      p_reason: 'Dibatalkan dari kasir (F7)',
    })

    if (error) {
      historyError.value = error.message || 'Gagal membatalkan transaksi.'
      return
    }

    showToast(`Transaksi ${sale.number} dibatalkan dan stok dikembalikan.`, 'success')
    await Promise.all([fetchSessionHistory(), fetchSessionSalesTotal()])
    if (detailSale.value?.id === sale.id) {
      detailSale.value = historySales.value.find((s) => s.id === sale.id) ?? null
    }
  } catch {
    historyError.value = 'Gagal terhubung ke server.'
  } finally {
    voidingSaleId.value = ''
  }
}

async function executeVoidSaleItem(sale: SaleRecord, item: SaleItemRecord, qtyToRemove: number) {
  if (sale.status === 'void' || deletingDetailItemId.value) return
  deletingDetailItemId.value = item.id
  detailError.value = ''

  try {
    const { error } = await supabase.rpc('void_sale_item', {
      p_sale_id: sale.id,
      p_sale_item_id: item.id,
      p_qty: qtyToRemove,
      p_reason: 'Hapus item dari kasir (F7)',
    })

    if (error) {
      detailError.value = error.message || 'Gagal menghapus item transaksi.'
      return
    }

    showToast(
      `Berhasil menghapus ${qtyToRemove} "${item.products?.name ?? 'Produk'}" dari ${sale.number} dan stok dikembalikan.`,
      'success'
    )
    await Promise.all([fetchSessionHistory(), fetchSessionSalesTotal()])
    const updated = historySales.value.find((s) => s.id === sale.id) ?? null
    detailSale.value = updated
    if (updated) {
      const len = updated.sale_items?.length ?? 0
      detailItemIndex.value = len === 0 ? -1 : Math.min(detailItemIndex.value, len - 1)
    }
  } catch {
    detailError.value = 'Gagal terhubung ke server.'
  } finally {
    deletingDetailItemId.value = ''
  }
}

function requestVoidSaleItem(sale: SaleRecord, item: SaleItemRecord) {
  if (sale.status === 'void' || deletingDetailItemId.value) return
  pendingVoidSale.value = sale
  pendingVoidItem.value = item
  voidItemQty.value = item.qty > 1 ? 1 : item.qty
  adminPinInput.value = ''
  adminPinError.value = ''
  adminPinModalOpen.value = true
}

function voidSaleFromHistory(sale: SaleRecord) {
  if (sale.id.startsWith('local-') || !isOnline.value) {
    showToast('Pembatalan transaksi hanya dapat dilakukan saat koneksi Online.', 'info')
    return
  }
  if (sale.status === 'void' || voidingSaleId.value) return
  if (authStore.canVoidSale) {
    executeVoidSaleFromHistory(sale)
    return
  }
  pendingVoidSale.value = sale
  pendingVoidItem.value = null
  voidItemQty.value = 1
  adminPinInput.value = ''
  adminPinError.value = ''
  adminPinModalOpen.value = true
}

function handleVoidQtyEnter(event: KeyboardEvent) {
  if (!authStore.canVoidSale) {
    event.preventDefault()
    voidAdminPinEl.value?.focus()
  }
}

async function submitAdminPinForVoid() {
  if (!pendingVoidSale.value || verifyingAdminPin.value) return
  adminPinError.value = ''

  if (pendingVoidItem.value) {
    const q = Number(voidItemQty.value)
    if (Number.isNaN(q) || q <= 0 || q > pendingVoidItem.value.qty) {
      adminPinError.value = `Jumlah harus antara 1 sampai ${pendingVoidItem.value.qty}.`
      return
    }
  }

  if (!authStore.canVoidSale) {
    const pin = adminPinInput.value.trim()
    if (!pin) {
      adminPinError.value = 'PIN Admin wajib diisi.'
      return
    }
  }

  verifyingAdminPin.value = true
  try {
    if (!authStore.canVoidSale) {
      const { error } = await supabase.rpc('verify_admin_pin', { p_pin: adminPinInput.value.trim() })
      if (error) {
        adminPinError.value = error.message || 'PIN Admin salah.'
        adminPinInput.value = ''
        return
      }
    }

    const sale = pendingVoidSale.value
    const item = pendingVoidItem.value
    const qtyToRemove = Number(voidItemQty.value)
    adminPinModalOpen.value = false
    pendingVoidSale.value = null
    pendingVoidItem.value = null
    if (item) {
      await executeVoidSaleItem(sale, item, qtyToRemove)
    } else {
      await executeVoidSaleFromHistory(sale)
    }
  } catch {
    adminPinError.value = 'Gagal terhubung ke server.'
  } finally {
    verifyingAdminPin.value = false
  }
}

function setDetailItemRowRef(el: unknown, index: number) {
  if (el instanceof HTMLTableRowElement) {
    detailItemRowRefs.value[index] = el
  }
}

watch(detailItemIndex, async (idx) => {
  const len = detailSale.value?.sale_items?.length ?? 0
  if (idx < 0 || idx >= len) return
  await nextTick()
  detailItemRowRefs.value[idx]?.scrollIntoView({ block: 'nearest' })
})

function handleDetailKeyDown(event: KeyboardEvent) {
  const items = detailSale.value?.sale_items ?? []
  if (items.length === 0) return
  if (event.key === 'ArrowDown') {
    event.preventDefault()
    detailItemIndex.value = Math.min(detailItemIndex.value + 1, items.length - 1)
  } else if (event.key === 'ArrowUp') {
    event.preventDefault()
    detailItemIndex.value = Math.max(detailItemIndex.value - 1, 0)
  } else if (event.key === 'Delete' && detailSale.value?.status === 'completed') {
    const selectedItem = items[detailItemIndex.value]
    if (selectedItem) {
      event.preventDefault()
      requestVoidSaleItem(detailSale.value, selectedItem)
    }
  }
}

function setHistoryRowRef(el: unknown, index: number) {
  if (el instanceof HTMLTableRowElement) {
    historyRowRefs.value[index] = el
  }
}

watch(historySelectedIndex, async (idx) => {
  if (idx < 0 || idx >= historySales.value.length) return
  await nextTick()
  historyRowRefs.value[idx]?.scrollIntoView({ block: 'nearest' })
})

function handleHistoryKeyDown(event: KeyboardEvent) {
  if (historySales.value.length === 0) return
  if (event.key === 'ArrowDown') {
    event.preventDefault()
    historySelectedIndex.value = Math.min(
      historySelectedIndex.value + 1,
      historySales.value.length - 1
    )
  } else if (event.key === 'ArrowUp') {
    event.preventDefault()
    historySelectedIndex.value = Math.max(historySelectedIndex.value - 1, 0)
  } else if (event.key === 'Enter') {
    const selected = historySales.value[historySelectedIndex.value]
    if (selected && !(event.target instanceof HTMLButtonElement)) {
      event.preventDefault()
      openSaleDetailModal(selected)
    }
  } else if (event.key === 'Delete') {
    const selected = historySales.value[historySelectedIndex.value]
    if (selected && selected.status === 'completed') {
      event.preventDefault()
      voidSaleFromHistory(selected)
    }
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

async function findProductByCode(code: string): Promise<Product | null> {
  const cleanCode = code.trim().toLowerCase()
  if (!cleanCode) return null

  if ((await offlineDb.products.count()) === 0 && isOnline.value) {
    await masterSyncStore.pullMasterData()
  }

  const matched = await offlineDb.products
    .filter((p) => p.is_active && p.code.trim().toLowerCase() === cleanCode)
    .first()

  return matched ?? null
}

async function searchProductsByName(keyword: string) {
  const safeKeyword = keyword.replace(/[(),]/g, ' ').trim().toLowerCase()
  if (!safeKeyword) {
    nameSearchResults.value = []
    nameSearchIndex.value = 0
    return
  }

  searchingByName.value = true
  try {
    if ((await offlineDb.products.count()) === 0 && isOnline.value) {
      await masterSyncStore.pullMasterData()
    }

    const matched = await offlineDb.products
      .filter((p) => p.is_active && p.name.toLowerCase().includes(safeKeyword))
      .toArray()

    matched.sort((a, b) => a.name.localeCompare(b.name, 'id-ID'))
    nameSearchResults.value = matched.slice(0, 15)
    nameSearchIndex.value = 0
  } catch {
    showToast('Gagal mencari produk dari database lokal.', 'error')
  } finally {
    searchingByName.value = false
  }
}

watch(nameSearchQuery, (val) => {
  if (nameSearchTimer) clearTimeout(nameSearchTimer)
  if (!val.trim()) {
    nameSearchResults.value = []
    nameSearchIndex.value = 0
    return
  }
  nameSearchTimer = setTimeout(() => {
    searchProductsByName(val)
  }, 180)
})

function setNameSearchRowRef(el: unknown, index: number) {
  if (el instanceof HTMLTableRowElement) {
    nameSearchRowRefs.value[index] = el
  }
}

watch(nameSearchIndex, async (idx) => {
  if (idx < 0 || idx >= nameSearchResults.value.length) return
  await nextTick()
  nameSearchRowRefs.value[idx]?.scrollIntoView({ block: 'nearest' })
})

function openNameSearchModal() {
  nameSearchQuery.value = ''
  nameSearchResults.value = []
  nameSearchIndex.value = 0
  nameSearchModalOpen.value = true
}

function handleNameSearchKeyDown(event: KeyboardEvent) {
  if (event.key === 'ArrowDown') {
    if (nameSearchResults.value.length > 0) {
      event.preventDefault()
      nameSearchIndex.value = Math.min(
        nameSearchIndex.value + 1,
        nameSearchResults.value.length - 1
      )
    }
  } else if (event.key === 'ArrowUp') {
    if (nameSearchResults.value.length > 0) {
      event.preventDefault()
      nameSearchIndex.value = Math.max(nameSearchIndex.value - 1, 0)
    }
  } else if (event.key === 'Enter') {
    event.preventDefault()
    const chosen = nameSearchResults.value[nameSearchIndex.value]
    if (chosen) {
      nameSearchModalOpen.value = false
      addProductToCart(chosen)
    }
  }
}

async function addProductToCart(product: Product, overrideQty?: number) {
  pageError.value = ''

  const parsedFromQuery = parseQtyAndKeyword(scanQuery.value)
  const qtyToAdd =
    overrideQty ??
    parsedFromQuery.qty ??
    (Number(pendingQty.value) > 0 ? Number(pendingQty.value) : 1)

  const existingIdx = cart.value.findIndex(
    (item) => item.productId === product.id && item.selectedUnitId === null
  )
  const nextQty =
    existingIdx >= 0
      ? Number((cart.value[existingIdx].qty + qtyToAdd).toFixed(2))
      : qtyToAdd

  if (product.stock <= 0 || nextQty > product.stock) {
    showToast(
      `Perhatian: Stok "${product.name}" saat ini ${product.stock} ${product.unit} (stok akan menjadi minus).`,
      'info',
      4500
    )
  }

  if (existingIdx >= 0) {
    cart.value[existingIdx].qty = nextQty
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
      buyPrice: product.buy_price,
      qty: qtyToAdd,
    })
    selectedCartIndex.value = cart.value.length - 1
  }

  scanQuery.value = ''
  pendingQty.value = 1
  await focusScanInput()
  await scrollCartRowIntoView(selectedCartIndex.value)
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
    if (cart.value.length > 0) {
      selectedCartIndex.value = Math.min(selectedCartIndex.value + 1, cart.value.length - 1)
    }
    return
  }

  if (event.key === 'ArrowUp') {
    event.preventDefault()
    if (cart.value.length > 0) {
      selectedCartIndex.value = Math.max(selectedCartIndex.value - 1, 0)
    }
    return
  }

  if (event.key === 'Enter') {
    event.preventDefault()
    const raw = scanQuery.value.trim()
    if (!raw) {
      if (cart.value.length > 0) {
        openPayModal()
      }
      return
    }

    const onlyQty = parseOnlyQtyCommand(raw)
    if (onlyQty !== null) {
      pendingQty.value = onlyQty
      scanQuery.value = ''
      await focusScanInput()
      return
    }

    const { qty: prefixQty, keyword } = parseQtyAndKeyword(raw)
    const matched = await findProductByCode(keyword)

    if (matched) {
      await addProductToCart(matched, prefixQty ?? undefined)
    } else {
      pageError.value = `Kode "${keyword}" tidak ditemukan. Tekan F3 untuk cari berdasarkan nama.`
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
  selectedPaymentMethodCode.value = 'tunai'
  paymentReference.value = ''
  pointsToRedeemInput.value = 0
  paidAmount.value = totalBelanja.value
  payError.value = ''
  payModalOpen.value = true
  nextTick(() => {
    payInput.value?.focus()
    payInput.value?.select()
  })
}

function selectPaymentMethod(code: string) {
  selectedPaymentMethodCode.value = code
  const chosen = activePaymentMethods.value.find((m) => m.code === code)
  if (chosen && chosen.kind !== 'tunai') {
    paidAmount.value = totalBelanja.value
    nextTick(() => {
      paymentRefInput.value?.focus()
    })
  } else {
    nextTick(() => {
      payInput.value?.focus()
      payInput.value?.select()
    })
  }
}

function handlePayModalKeyDown(event: KeyboardEvent) {
  if (event.key === 'Enter' && paying.value) {
    event.preventDefault()
    return
  }

  const methods = activePaymentMethods.value
  if (methods.length === 0) return

  if (event.key === 'ArrowLeft' || event.key === 'ArrowRight') {
    if (event.target === paymentRefInput.value) return
    event.preventDefault()
    const curIdx = methods.findIndex((m) => m.code === selectedPaymentMethodCode.value)
    const baseIdx = curIdx >= 0 ? curIdx : 0
    const delta = event.key === 'ArrowRight' ? 1 : -1
    const nextIdx = (baseIdx + delta + methods.length) % methods.length
    selectPaymentMethod(methods[nextIdx].code)
    return
  }

  if (
    (event.key === '1' || event.key === '2' || event.key === '3') &&
    event.target !== payInput.value &&
    event.target !== paymentRefInput.value
  ) {
    const idx = Number(event.key) - 1
    if (methods[idx]) {
      event.preventDefault()
      selectPaymentMethod(methods[idx].code)
    }
  }
}

async function saveOfflinePendingSale(paid: number) {
  const now = new Date()
  const occurredAt = now.toISOString()
  const localNumber = await nextLocalReceiptNumber(now)
  const total = totalBelanja.value
  const change = Number((paid - total).toFixed(2))
  const activeCustomer = selectedCustomer.value
  const subtotal = subtotalBelanja.value
  const memDisc = memberDiscountAmount.value
  const ptsRedeemed = effectivePointsRedeemed.value
  const ptsDisc = pointsDiscountAmount.value
  const ptsEarned = estimatedPointsEarned.value

  const offlineItems: PendingSaleItem[] = cart.value.map((item) => {
    const selectedOpt = item.unitOptions.find((u) => u.unitId === item.selectedUnitId)
    const factor = selectedOpt?.factor ?? 1
    const baseQty = Number((Number(item.qty) * factor).toFixed(2))
    const basePrice = Number((item.unitPrice / factor).toFixed(2))
    return {
      product_id: item.productId,
      product_name: item.name,
      unit_label: item.baseUnit,
      qty: baseQty,
      price: basePrice,
      buy_price: Number(item.buyPrice ?? 0),
    }
  })

  await putPendingSale({
    client_request_id: requestId.value,
    local_number: localNumber,
    occurred_at: occurredAt,
    items: offlineItems,
    total,
    paid,
    change,
    payment_method_code: activePaymentMethod.value.code,
    payment_reference: isCashPayment.value ? '' : paymentReference.value.trim(),
    customer_id: activeCustomer?.id ?? null,
    customer_name: activeCustomer?.name ?? undefined,
    subtotal,
    member_discount_amount: memDisc,
    points_redeemed: ptsRedeemed,
    points_discount_amount: ptsDisc,
    status: 'pending',
    retry_count: 0,
    next_retry_at: null,
    last_error: '',
    created_at: occurredAt,
  })

  // Kurangi stok lokal di Dexie agar tampilan stok kasir tetap akurat saat offline
  for (const it of offlineItems) {
    if (!it.product_id || it.is_service || it.is_manual) continue
    const localProd = await offlineDb.products.get(it.product_id)
    if (localProd) {
      await offlineDb.products.update(it.product_id, {
        stock: Number((localProd.stock - it.qty).toFixed(2)),
      })
    }
  }

  if (activeCustomer?.is_member) {
    const newPts = Math.max(0, Number(activeCustomer.points_balance ?? 0) - ptsRedeemed + ptsEarned)
    await offlineDb.customers.update(activeCustomer.id, { points_balance: newPts }).catch(() => {})
    const idx = customersList.value.findIndex((c) => c.id === activeCustomer.id)
    if (idx >= 0) {
      customersList.value[idx] = { ...customersList.value[idx], points_balance: newPts }
    }
  }

  await syncStore.refreshRecords()

  lastSaleSuccess.value = {
    number: localNumber,
    total,
    paid,
    change,
    duplicate: false,
  }

  lastSaleReceipt.value = {
    number: localNumber,
    createdAt: occurredAt,
    status: 'completed',
    total,
    paid,
    change,
    paymentMethodCode: activePaymentMethod.value.code,
    paymentMethodName: activePaymentMethod.value.name,
    paymentReference: isCashPayment.value ? '' : paymentReference.value.trim(),
    customerName: activeCustomer?.name ?? undefined,
    memberCode: activeCustomer?.is_member ? activeCustomer.member_code : undefined,
    subtotal,
    memberDiscountAmount: memDisc,
    pointsRedeemed: ptsRedeemed,
    pointsDiscountAmount: ptsDisc,
    pointsEarned: ptsEarned,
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

  sessionSalesTotal.value = Number((sessionSalesTotal.value + total).toFixed(2))
  cart.value = []
  selectedCartIndex.value = -1
  selectedCustomer.value = null
  pointsToRedeemInput.value = 0
  requestId.value = crypto.randomUUID()
  payModalOpen.value = false
  await nextTick()
  if (tauriDesktop && lastSaleReceipt.value) {
    await trySilentPrintReceipt(lastSaleReceipt.value, false)
    openMemberPromptIfReady()
  } else {
    receiptModalOpen.value = true
  }
}

async function submitPayment() {
  if (paying.value || !payModalOpen.value || cart.value.length === 0) return
  payError.value = ''

  const paid = isCashPayment.value ? Number(paidAmount.value) : totalBelanja.value
  const refText = isCashPayment.value ? '' : paymentReference.value.trim()
  const pmCode = activePaymentMethod.value.code
  const pmName = activePaymentMethod.value.name

  if (Number.isNaN(paid) || paid < totalBelanja.value) {
    payError.value = 'Uang dibayar kurang dari total belanja.'
    payInput.value?.focus()
    payInput.value?.select()
    return
  }

  paying.value = true
  try {
    if (!isOnline.value) {
      await saveOfflinePendingSale(paid)
      return
    }

    const itemsPayload = cart.value.map((item) => ({
      product_id: item.productId,
      unit_id: item.selectedUnitId ?? '',
      qty: Number(item.qty),
    }))

    const activeCustomer = selectedCustomer.value
    const ptsRedeemedInput = effectivePointsRedeemed.value
    const { data, error } = await supabase.rpc('create_sale', {
      p_request_id: requestId.value,
      p_paid: paid,
      p_items: itemsPayload,
      p_session_id: activeSession.value?.id ?? null,
      p_payment_method_code: pmCode,
      p_payment_reference: refText,
      p_customer_id: activeCustomer?.id ?? null,
      p_points_redeemed: ptsRedeemedInput,
    })

    if (error) {
      // Jika gagal karena koneksi terputus di tengah jalan, simpan ke pending_sales lokal
      const errMsg = String(error.message ?? '').toLowerCase()
      if (!navigator.onLine || errMsg.includes('failed to fetch') || errMsg.includes('network')) {
        await saveOfflinePendingSale(paid)
        return
      }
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
      subtotal?: number
      member_discount_amount?: number
      points_redeemed?: number
      points_discount_amount?: number
      points_earned?: number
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
      paymentMethodCode: pmCode,
      paymentMethodName: pmName,
      paymentReference: refText,
      customerName: activeCustomer?.name ?? undefined,
      memberCode: activeCustomer?.is_member ? activeCustomer.member_code : undefined,
      subtotal: Number(res?.subtotal ?? subtotalBelanja.value),
      memberDiscountAmount: Number(res?.member_discount_amount ?? memberDiscountAmount.value),
      pointsRedeemed: Number(res?.points_redeemed ?? ptsRedeemedInput),
      pointsDiscountAmount: Number(res?.points_discount_amount ?? pointsDiscountAmount.value),
      pointsEarned: Number(res?.points_earned ?? estimatedPointsEarned.value),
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

    // Kurangi stok lokal di Dexie agar stok kasir tetap sinkron sebelum pull berikutnya
    for (const item of cart.value) {
      const selectedOpt = item.unitOptions.find((u) => u.unitId === item.selectedUnitId)
      const factor = selectedOpt?.factor ?? 1
      const baseQty = Number((Number(item.qty) * factor).toFixed(2))
      const localProd = await offlineDb.products.get(item.productId)
      if (localProd) {
        await offlineDb.products.update(item.productId, {
          stock: Number((localProd.stock - baseQty).toFixed(2)),
        })
      }
    }

    // Update poin lokal member jika ada
    if (activeCustomer?.is_member) {
      const ptsRedeemedActual = Number(res?.points_redeemed ?? ptsRedeemedInput)
      const ptsEarnedActual = Number(res?.points_earned ?? estimatedPointsEarned.value)
      const newPts = Math.max(
        0,
        Number(activeCustomer.points_balance ?? 0) - ptsRedeemedActual + ptsEarnedActual
      )
      await offlineDb.customers.update(activeCustomer.id, { points_balance: newPts }).catch(() => {})
      const idx = customersList.value.findIndex((c) => c.id === activeCustomer.id)
      if (idx >= 0) {
        customersList.value[idx] = { ...customersList.value[idx], points_balance: newPts }
      }
    }

    // Reset keranjang dan buat requestId baru hanya jika sukses
    cart.value = []
    selectedCartIndex.value = -1
    selectedCustomer.value = null
    pointsToRedeemInput.value = 0
    requestId.value = crypto.randomUUID()
    payModalOpen.value = false
    await fetchSessionSalesTotal()
    await nextTick()
    if (tauriDesktop && lastSaleReceipt.value) {
      await trySilentPrintReceipt(lastSaleReceipt.value, false)
      openMemberPromptIfReady()
    } else {
      receiptModalOpen.value = true
    }
  } catch {
    // Koneksi terputus -> simpan ke pending_sales lokal
    await saveOfflinePendingSale(paid)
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
    openMemberPromptIfReady()
  }
})

watch(memberPromptModalOpen, (open) => {
  if (!open && !customerModalOpen.value) {
    nextTick(() => {
      focusScanInput()
    })
  }
})

watch(historyModalOpen, (open) => {
  if (!open) {
    focusScanInput()
  }
})

watch(nameSearchModalOpen, (open) => {
  if (!open) {
    focusScanInput()
  }
})

function handleGlobalScanCapture(event: KeyboardEvent) {
  if (!activeSession.value || isAnyModalOpen.value) return
  if (event.ctrlKey || event.altKey || event.metaKey) return
  if (event.key.length !== 1) return

  const target = event.target
  if (
    target instanceof HTMLInputElement ||
    target instanceof HTMLTextAreaElement ||
    target instanceof HTMLSelectElement
  ) {
    return
  }

  scanInput.value?.focus()
}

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
      key: 'F3',
      label: 'Cari Nama',
      handler: () => {
        if (activeSession.value && !isAnyModalOpen.value) {
          openNameSearchModal()
        }
      },
    },
    {
      key: 'F4',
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
      key: 'F7',
      label: 'Riwayat Hari Ini',
      handler: () => {
        if (activeSession.value && !isAnyModalOpen.value) openHistoryModal()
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
      key: 'p',
      alt: true,
      label: 'Pelanggan',
      handler: () => {
        if (activeSession.value && !isAnyModalOpen.value) openCustomerModal()
      },
    },
    {
      key: 'Escape',
      label: 'Batal',
      handler: () => {
        if (!isAnyModalOpen.value) {
          scanQuery.value = ''
          pendingQty.value = 1
          focusScanInput()
        }
      },
    },
  ],
  [
    {
      keys: 'F3',
      label: 'Cari',
      action: () => {
        if (activeSession.value && !isAnyModalOpen.value) openNameSearchModal()
      },
    },
    {
      keys: 'F4',
      label: 'Qty',
      action: () => focusQtySelected(),
    },
    {
      keys: 'Del',
      label: 'Hapus',
      action: () => {
        if (!isAnyModalOpen.value && selectedCartItem.value) {
          requestDeleteCartItem(selectedCartIndex.value)
        }
      },
    },
    {
      keys: 'F9',
      label: 'Bayar',
      action: () => {
        if (!isAnyModalOpen.value) openPayModal()
      },
    },
    {
      keys: 'Alt+P',
      label: 'Pelanggan',
      action: () => {
        if (activeSession.value && !isAnyModalOpen.value) openCustomerModal()
      },
    },
    {
      keys: 'Esc',
      label: 'Batal',
      action: () => {
        if (!isAnyModalOpen.value) {
          scanQuery.value = ''
          pendingQty.value = 1
          focusScanInput()
        }
      },
    },
  ]
)

onMounted(async () => {
  window.addEventListener('keydown', handleGlobalScanCapture)
  const storageCheck = await ensureOfflineStorageReady()
  if (!storageCheck.ok) {
    storageBlockedError.value = storageCheck.error
    loadingSession.value = false
    return
  }

  await ensureOutletCacheIsolation(authStore.user?.id)
  const localCount = await offlineDb.products.count()
  if (localCount === 0 && isOnline.value) {
    await masterSyncStore.pullMasterData()
  }
  await loadLocalPaymentMethods()
  await loadCustomersAndMembershipSettings()
  await fetchActiveSession()
})

onUnmounted(() => {
  window.removeEventListener('keydown', handleGlobalScanCapture)
  if (nameSearchTimer) clearTimeout(nameSearchTimer)
})
</script>

<template>
  <section v-if="storageBlockedError" class="flex h-full items-center justify-center p-4">
    <div
      role="alert"
      class="w-full max-w-lg rounded-lg border-2 border-red-300 bg-red-50 p-6 text-red-900 shadow-sm"
    >
      <h2 class="text-lg font-bold text-red-800">Penyimpanan Lokal Tidak Tersedia</h2>
      <p class="mt-2 text-sm text-red-800">
        {{ storageBlockedError }}
      </p>
      <p class="mt-2 text-xs text-red-700">
        Kasir tidak dapat melakukan transaksi tanpa penyimpanan lokal. Pastikan tidak menggunakan
        mode Incognito/Privat, bebaskan ruang disk, atau izinkan penyimpanan situs di pengaturan
        browser, lalu muat ulang halaman.
      </p>
    </div>
  </section>

  <div v-else-if="loadingSession" class="flex h-full items-center justify-center text-sm text-slate-500">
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
          <div class="mt-1.5 flex items-center justify-between rounded-md bg-teal-50 px-3 py-1.5 text-xs">
            <span class="text-teal-800">Nominal terbaca:</span>
            <span class="font-bold text-teal-900">{{ formatCurrency(Number(openCash) || 0) }}</span>
          </div>
          <p class="mt-1 text-xs text-slate-500">
            Isi 0 jika tidak ada modal awal di laci. Tekan Enter untuk buka kasir.
          </p>
        </div>

        <button
          type="submit"
          :disabled="openingSession"
          class="w-full rounded-md bg-teal-600 px-4 py-2.5 text-sm font-semibold text-white hover:bg-teal-700 disabled:opacity-60"
        >
          {{ openingSession ? 'Membuka Kasir...' : 'Buka Kasir (Enter)' }}
        </button>
      </form>
    </div>
  </section>

  <section v-else class="flex h-full flex-col gap-4">
    <div class="flex flex-wrap items-stretch justify-between gap-4">
      <div class="flex min-w-0 flex-1 items-stretch gap-3">
        <div
          class="flex h-20 w-20 shrink-0 items-center justify-center overflow-hidden rounded-lg border border-slate-200 bg-white p-1.5 shadow-sm"
        >
          <img
            v-if="outletStore.profile.logo_url"
            :src="outletStore.profile.logo_url"
            :alt="outletStore.profile.name"
            class="h-full w-full object-contain"
          />
          <svg
            v-else
            xmlns="http://www.w3.org/2000/svg"
            viewBox="0 0 24 24"
            fill="none"
            stroke="currentColor"
            stroke-width="1.75"
            stroke-linecap="round"
            stroke-linejoin="round"
            class="h-10 w-10 text-slate-400"
            aria-hidden="true"
          >
            <path d="M3 9l1-5h16l1 5" />
            <path d="M3 9a3 3 0 0 0 6 0 3 3 0 0 0 6 0 3 3 0 0 0 6 0" />
            <path d="M5 12v8h14v-8" />
            <path d="M10 20v-5h4v5" />
          </svg>
        </div>

        <div class="flex min-w-0 flex-1 flex-col justify-between gap-2">
          <div>
            <div class="flex flex-wrap items-center gap-2">
              <h2 class="text-xl font-bold leading-none text-slate-900">Kasir</h2>
              <span class="rounded-full bg-slate-200 px-2.5 py-0.5 text-xs font-medium text-slate-800">
                Tanggal: {{ activeSession.transaction_date }} · Modal Awal:
                {{ formatCurrency(activeSession.opening_cash) }} · Penjualan:
                <strong class="text-emerald-700">{{ formatCurrency(sessionSalesTotal) }}</strong>
              </span>
            </div>
            <p class="mt-0.5 text-xs text-slate-600">
              Scan barcode atau ketik nama barang lalu Enter. Tekan Enter (saat scan kosong) atau F9
              untuk bayar.
            </p>
          </div>

          <div class="flex min-w-0 items-stretch gap-2">
            <div class="w-20 shrink-0">
              <label for="kasir-qty-awal" class="sr-only">Qty scan berikutnya</label>
              <div class="flex h-full items-center rounded-md border border-slate-300 bg-white px-2">
                <span class="text-xs font-semibold text-slate-500">Qty</span>
                <input
                  id="kasir-qty-awal"
                  v-model.number="pendingQty"
                  type="number"
                  min="0.01"
                  step="any"
                  class="w-full bg-transparent text-right text-sm font-bold text-slate-900 focus:outline-none"
                  @keydown.enter.prevent="focusScanInput()"
                />
              </div>
            </div>

            <div class="relative min-w-0 flex-1 max-w-xl">
              <label for="kasir-scan" class="sr-only">Scan barcode atau ketik kode barang</label>
              <input
                id="kasir-scan"
                ref="scanInput"
                v-model="scanQuery"
                type="text"
                placeholder="Scan barcode / ketik kode (+10 Enter)... (F3: Cari Nama)"
                class="w-full rounded-md border-2 border-teal-500 bg-white px-3 py-1.5 text-sm font-medium text-slate-900 shadow-sm"
                @keydown="handleScanKeyDown"
              />
              <span
                v-if="pendingQty !== 1"
                class="absolute right-2.5 top-1/2 -translate-y-1/2 rounded-full bg-amber-100 px-2 py-0.5 text-[11px] font-bold text-amber-800"
              >
                {{ pendingQty }}x
              </span>
            </div>
          </div>
        </div>
      </div>

      <div class="flex shrink-0 flex-col items-end justify-center px-1">
        <span class="text-[11px] font-bold uppercase tracking-wider text-slate-500">
          Total
        </span>
        <span class="mt-0.5 text-4xl font-extrabold leading-none tracking-tight text-emerald-700 sm:text-5xl">
          {{ formatCurrency(totalBelanja) }}
        </span>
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

    <div class="flex min-h-0 flex-1 flex-col overflow-hidden rounded-lg border border-slate-200 bg-white shadow-sm">
      <div class="flex-1 overflow-auto">
        <table class="min-w-full divide-y divide-slate-200 text-sm">
          <thead class="bg-slate-100 text-xs font-semibold uppercase text-slate-700">
            <tr>
              <th class="px-4 py-2.5 text-left">Produk</th>
              <th class="w-40 px-3 py-2.5 text-left">Satuan</th>
              <th class="w-32 px-3 py-2.5 text-right">Harga</th>
              <th class="w-28 px-3 py-2.5 text-right">Qty (F4)</th>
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
              :ref="(el) => setCartRowRef(el, idx)"
              class="cursor-pointer"
              :class="
                idx === selectedCartIndex
                  ? 'bg-teal-50 ring-1 ring-inset ring-teal-500'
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

      <div class="flex flex-wrap items-center justify-between gap-3 border-t border-slate-200 bg-slate-50 px-4 py-2.5">
        <div class="flex flex-wrap items-center gap-3">
          <div class="text-xs text-slate-600">
            Jumlah item: <strong class="text-slate-900">{{ cart.length }}</strong>
          </div>
          <div class="flex flex-wrap items-center gap-1.5">
            <button
              type="button"
              class="rounded border border-slate-300 bg-white px-2.5 py-1 text-[11px] font-semibold text-slate-700 hover:bg-slate-100"
              @click="openEditSessionModal"
            >
              Ubah Tanggal / Modal (F6)
            </button>
            <button
              type="button"
              class="rounded border border-slate-300 bg-white px-2.5 py-1 text-[11px] font-semibold text-slate-700 hover:bg-slate-100"
              @click="openHistoryModal"
            >
              Riwayat (F7)
            </button>
            <button
              v-if="tauriDesktop && lastSaleReceipt && lastPrintFailed"
              type="button"
              :disabled="printingReceipt"
              class="rounded border border-amber-400 bg-amber-50 px-2.5 py-1 text-[11px] font-semibold text-amber-900 hover:bg-amber-100 disabled:opacity-60"
              @click="handleReprintLastReceipt"
            >
              {{ printingReceipt ? 'Mencetak...' : 'Cetak Ulang Struk' }}
            </button>
            <button
              type="button"
              class="rounded border border-slate-300 bg-white px-2.5 py-1 text-[11px] font-semibold text-slate-700 hover:bg-slate-100"
              @click="openCloseCashierModal"
            >
              Tutup Kasir (F8)
            </button>
            <button
              type="button"
              class="rounded border px-2.5 py-1 text-xs font-semibold transition-colors"
              :class="
                selectedCustomer
                  ? 'border-teal-600 bg-teal-50 text-teal-900 hover:bg-teal-100'
                  : 'border-slate-300 bg-white text-slate-700 hover:bg-slate-100'
              "
              @click="openCustomerModal"
            >
              <template v-if="selectedCustomer">
                {{ selectedCustomer.is_member ? '★ ' : '' }}{{ selectedCustomer.name }}
                <span v-if="selectedCustomer.is_member" class="ml-1 text-[10px] font-bold text-amber-700">
                  ({{ selectedCustomer.points_balance }} poin)
                </span>
              </template>
              <template v-else>
                Pelanggan: Umum (Alt+P)
              </template>
            </button>

            <button
              type="button"
              :disabled="cart.length === 0"
              class="rounded bg-emerald-600 px-3 py-1 text-xs font-bold text-white shadow-sm hover:bg-emerald-700 disabled:cursor-not-allowed disabled:opacity-50"
              @click="openPayModal"
            >
              Bayar (Enter / F9)
            </button>
          </div>
        </div>

        <div class="text-right">
          <div v-if="memberDiscountAmount > 0" class="text-[11px] font-medium text-teal-700">
            Subtotal {{ formatCurrency(subtotalBelanja) }} · Diskon Member -{{ formatCurrency(memberDiscountAmount) }}
          </div>
          <span class="text-sm font-medium text-slate-600">Total Belanja:</span>
          <span class="ml-2 text-2xl font-extrabold text-slate-900">
            {{ formatCurrency(totalBelanja) }}
          </span>
        </div>
      </div>
    </div>

    <BaseModal v-model="payModalOpen" title="Pembayaran (F9)">
      <form class="space-y-4" @submit.prevent="submitPayment" @keydown="handlePayModalKeyDown">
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
          <div
            v-if="memberDiscountAmount > 0 || pointsDiscountAmount > 0"
            class="mt-1.5 space-y-0.5 text-xs text-slate-600"
          >
            <div>Subtotal: {{ formatCurrency(subtotalBelanja) }}</div>
            <div v-if="memberDiscountAmount > 0" class="text-emerald-700">
              Diskon Member ({{ membershipSettings.member_discount_percent }}%): -{{ formatCurrency(memberDiscountAmount) }}
            </div>
            <div v-if="pointsDiscountAmount > 0" class="text-amber-700">
              Tukar {{ effectivePointsRedeemed }} Poin: -{{ formatCurrency(pointsDiscountAmount) }}
            </div>
          </div>
        </div>

        <div
          v-if="selectedCustomer"
          class="rounded-md border border-teal-200 bg-teal-50/70 px-3 py-2 text-xs text-teal-900"
        >
          <div class="flex items-center justify-between gap-2">
            <div>
              <span class="font-bold">{{ selectedCustomer.name }}</span>
              <span
                v-if="selectedCustomer.is_member"
                class="ml-1.5 rounded bg-amber-100 px-1.5 py-0.5 text-[10px] font-bold text-amber-800"
              >
                Member · {{ selectedCustomer.member_code }}
              </span>
            </div>
            <span v-if="selectedCustomer.is_member" class="font-semibold">
              Saldo: {{ selectedCustomer.points_balance }} poin
            </span>
          </div>

          <div
            v-if="selectedCustomer.is_member && maxRedeemablePoints > 0"
            class="mt-2 flex items-center justify-between gap-2 border-t border-teal-200 pt-2"
          >
            <label for="kasir-tukar-poin" class="font-medium text-teal-900">
              Tukar Poin (maks {{ maxRedeemablePoints }}):
            </label>
            <div class="flex items-center gap-1.5">
              <input
                id="kasir-tukar-poin"
                v-model.number="pointsToRedeemInput"
                type="number"
                min="0"
                :max="maxRedeemablePoints"
                step="1"
                class="w-24 rounded border border-teal-300 bg-white px-2 py-1 text-right text-xs font-bold text-slate-900"
                @input="paidAmount = !isCashPayment || paidAmount < totalBelanja ? totalBelanja : paidAmount"
              />
              <button
                type="button"
                class="rounded border border-teal-400 bg-white px-2 py-1 text-[11px] font-semibold text-teal-800 hover:bg-teal-100"
                @click="
                  pointsToRedeemInput = maxRedeemablePoints;
                  paidAmount = totalBelanja;
                "
              >
                Pakai Maks
              </button>
            </div>
          </div>
          <div
            v-if="selectedCustomer.is_member && estimatedPointsEarned > 0"
            class="mt-1 text-[11px] text-teal-800"
          >
            Estimasi poin didapat: +{{ estimatedPointsEarned }} poin
          </div>
        </div>

        <div>
          <div class="mb-1.5 flex items-center justify-between text-xs font-medium text-slate-700">
            <span>Metode Pembayaran</span>
            <span class="text-slate-500">← / → atau 1-3</span>
          </div>
          <div class="grid grid-cols-3 gap-2">
            <button
              v-for="(pm, idx) in activePaymentMethods"
              :key="pm.code"
              type="button"
              class="rounded-md border px-3 py-2 text-center text-xs font-semibold transition-colors"
              :class="
                selectedPaymentMethodCode === pm.code
                  ? 'border-teal-600 bg-teal-50 text-teal-900 ring-1 ring-teal-600'
                  : 'border-slate-300 bg-white text-slate-700 hover:bg-slate-50'
              "
              @click="selectPaymentMethod(pm.code)"
            >
              <span class="mr-1 font-mono text-[10px] text-slate-500">[{{ idx + 1 }}]</span>
              {{ pm.name }}
            </button>
          </div>
        </div>

        <template v-if="isCashPayment">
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
            <div class="mt-1.5 flex items-center justify-between rounded-md bg-teal-50 px-3 py-1 text-xs">
              <span class="text-teal-800">Nominal dibayar:</span>
              <span class="font-bold text-teal-900">{{ formatCurrency(Number(paidAmount) || 0) }}</span>
            </div>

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
        </template>

        <template v-else>
          <div class="rounded-md border border-teal-200 bg-teal-50/70 px-4 py-3 text-xs text-teal-900">
            Jumlah bayar otomatis sesuai total (<strong>{{ formatCurrency(totalBelanja) }}</strong>), tanpa kembalian.
          </div>

          <div>
            <label for="referensi-bayar" class="block text-sm font-medium text-slate-700">
              No. Referensi {{ activePaymentMethod.name }} (Opsional)
            </label>
            <input
              id="referensi-bayar"
              ref="paymentRefInput"
              v-model="paymentReference"
              type="text"
              placeholder="Contoh: kode approval / bukti transfer"
              class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
            />
          </div>
        </template>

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
            :disabled="paying || (isCashPayment && changeAmount < 0)"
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

    <BaseModal v-model="nameSearchModalOpen" title="Cari Barang Berdasarkan Nama (F3)" max-width="max-w-2xl">
      <div class="space-y-3" @keydown="handleNameSearchKeyDown">
        <div>
          <label for="cari-nama-barang" class="sr-only">Ketik nama barang</label>
          <input
            id="cari-nama-barang"
            v-model="nameSearchQuery"
            data-autofocus
            type="text"
            placeholder="Ketik nama barang..."
            class="w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
        </div>

        <div class="max-h-72 overflow-auto rounded-md border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-100 font-semibold text-slate-700">
              <tr>
                <th class="px-3 py-2 text-left">Kode</th>
                <th class="px-3 py-2 text-left">Nama Produk</th>
                <th class="px-3 py-2 text-right">Stok</th>
                <th class="px-3 py-2 text-right">Harga</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-200 bg-white">
              <tr v-if="searchingByName">
                <td colspan="4" class="px-3 py-6 text-center text-slate-500">
                  Mencari barang...
                </td>
              </tr>
              <tr v-else-if="!nameSearchQuery.trim()">
                <td colspan="4" class="px-3 py-6 text-center text-slate-500">
                  Ketik nama barang untuk mencari.
                </td>
              </tr>
              <tr v-else-if="nameSearchResults.length === 0">
                <td colspan="4" class="px-3 py-6 text-center text-slate-500">
                  Barang dengan nama tersebut tidak ditemukan.
                </td>
              </tr>
              <tr
                v-for="(prod, idx) in nameSearchResults"
                v-else
                :key="prod.id"
                :ref="(el) => setNameSearchRowRef(el, idx)"
                class="cursor-pointer"
                :class="
                  idx === nameSearchIndex
                    ? 'bg-teal-50 font-semibold text-teal-900'
                    : 'hover:bg-slate-50'
                "
                @click="nameSearchModalOpen = false; addProductToCart(prod)"
              >
                <td class="px-3 py-2 font-mono text-slate-600">{{ prod.code }}</td>
                <td class="px-3 py-2 text-slate-900">{{ prod.name }}</td>
                <td
                  class="px-3 py-2 text-right"
                  :class="prod.stock <= 0 ? 'font-semibold text-red-600' : 'text-slate-600'"
                >
                  {{ prod.stock }} {{ prod.unit }}
                </td>
                <td class="px-3 py-2 text-right font-semibold text-slate-900">
                  {{ formatCurrency(prod.sell_price) }}
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <div class="flex items-center justify-between text-xs text-slate-500">
          <span>↑/↓: Pilih · Enter: Tambah ke Keranjang · Esc: Tutup</span>
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-3 py-1.5 font-medium text-slate-700 hover:bg-slate-100"
            @click="nameSearchModalOpen = false"
          >
            Tutup (Esc)
          </button>
        </div>
      </div>
    </BaseModal>

    <Receipt58mmModal
      v-model="receiptModalOpen"
      :receipt="lastSaleReceipt"
      :silent-print="tauriDesktop"
      :printing="printingReceipt"
      :print-failed="lastPrintFailed"
      @reprint="handleReprintLastReceipt"
    />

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
          <div class="mt-1.5 flex items-center justify-between rounded-md bg-teal-50 px-3 py-1.5 text-xs">
            <span class="text-teal-800">Nominal terbaca:</span>
            <span class="font-bold text-teal-900">{{ formatCurrency(Number(closingCashInput) || 0) }}</span>
          </div>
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
          <div class="mt-1.5 flex items-center justify-between rounded-md bg-teal-50 px-3 py-1.5 text-xs">
            <span class="text-teal-800">Nominal terbaca:</span>
            <span class="font-bold text-teal-900">{{ formatCurrency(Number(editSessionCash) || 0) }}</span>
          </div>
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
            class="rounded-md bg-teal-600 px-4 py-2 text-sm font-semibold text-white hover:bg-teal-700 disabled:opacity-60"
          >
            {{ savingEditSession ? 'Menyimpan...' : 'Simpan Perubahan (Enter)' }}
          </button>
        </div>
      </form>
    </BaseModal>

    <BaseModal
      v-model="historyModalOpen"
      :title="`Riwayat Transaksi (${activeSession.transaction_date})`"
      max-width="max-w-3xl"
    >
      <div class="space-y-3 outline-none" tabindex="0" data-autofocus @keydown="handleHistoryKeyDown">
        <div
          v-if="historyError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ historyError }}
        </div>

        <div class="max-h-80 overflow-auto rounded-md border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-100 font-semibold text-slate-700">
              <tr>
                <th class="px-3 py-2 text-left">No. Struk</th>
                <th class="px-3 py-2 text-left">Jam</th>
                <th class="px-3 py-2 text-left">Metode</th>
                <th class="px-3 py-2 text-left">Item</th>
                <th class="px-3 py-2 text-right">Total</th>
                <th class="px-3 py-2 text-center">Status</th>
                <th class="px-3 py-2 text-right">Aksi</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-200 bg-white">
              <tr v-if="loadingHistory">
                <td colspan="7" class="px-3 py-6 text-center text-slate-500">
                  Memuat riwayat transaksi...
                </td>
              </tr>
              <tr v-else-if="historySales.length === 0">
                <td colspan="7" class="px-3 py-6 text-center text-slate-500">
                  Belum ada transaksi pada tanggal {{ activeSession.transaction_date }}.
                </td>
              </tr>
              <tr
                v-for="(sale, idx) in historySales"
                v-else
                :key="sale.id"
                :ref="(el) => setHistoryRowRef(el, idx)"
                class="cursor-pointer"
                :class="
                  idx === historySelectedIndex
                    ? 'bg-teal-50 ring-1 ring-inset ring-teal-500'
                    : 'hover:bg-slate-50'
                "
                @click="historySelectedIndex = idx"
              >
                <td class="px-3 py-2 font-mono font-semibold text-slate-900">
                  {{ sale.number }}
                </td>
                <td class="px-3 py-2 text-slate-600">{{ formatDateTime(sale.created_at) }}</td>
                <td class="px-3 py-2">
                  <div class="font-medium text-slate-800">
                    {{ paymentMethodLabel(sale.payment_method_code) }}
                  </div>
                  <div v-if="sale.payment_reference" class="font-mono text-[10px] text-slate-500">
                    {{ sale.payment_reference }}
                  </div>
                </td>
                <td class="px-3 py-2 text-slate-700">
                  {{
                    (sale.sale_items ?? [])
                      .map((it) => `${it.products?.name ?? 'Produk'} (${it.qty})`)
                      .join(', ') || '-'
                  }}
                </td>
                <td class="px-3 py-2 text-right font-semibold text-slate-900">
                  {{ formatCurrency(sale.total) }}
                </td>
                <td class="px-3 py-2 text-center">
                  <span
                    class="inline-flex rounded-full px-2 py-0.5 text-[11px] font-medium"
                    :class="
                      sale.status === 'void'
                        ? 'bg-red-100 text-red-800'
                        : 'bg-emerald-100 text-emerald-800'
                    "
                  >
                    {{ sale.status === 'void' ? 'Batal' : 'Selesai' }}
                  </span>
                </td>
                <td class="px-3 py-2 text-right">
                  <div class="inline-flex items-center gap-1.5">
                    <button
                      type="button"
                      class="rounded border border-slate-300 bg-white px-2 py-1 text-[11px] font-medium text-slate-700 hover:bg-slate-100"
                      @click.stop="openSaleDetailModal(sale)"
                    >
                      Detail
                    </button>
                    <button
                      type="button"
                      class="rounded border border-slate-300 bg-white px-2 py-1 text-[11px] font-medium text-slate-700 hover:bg-slate-100"
                      @click.stop="reprintFromHistory(sale)"
                    >
                      Cetak
                    </button>
                    <button
                      type="button"
                      :disabled="sale.status === 'void' || voidingSaleId === sale.id"
                      class="rounded border border-red-200 bg-red-50 px-2 py-1 text-[11px] font-medium text-red-700 hover:bg-red-100 disabled:cursor-not-allowed disabled:opacity-40"
                      @click.stop="voidSaleFromHistory(sale)"
                    >
                      {{ voidingSaleId === sale.id ? 'Proses...' : 'Hapus / Batal' }}
                    </button>
                  </div>
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <div class="flex flex-wrap items-center justify-between gap-2 text-xs text-slate-500">
          <span>↑/↓: Pilih · Enter: Detail · Del: Hapus/Batalkan · Esc: Tutup</span>
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-1.5 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="historyModalOpen = false"
          >
            Tutup (Esc)
          </button>
        </div>
      </div>
    </BaseModal>

    <BaseModal
      v-model="saleDetailModalOpen"
      :title="`Detail Transaksi ${detailSale?.number ?? ''}`"
      max-width="max-w-2xl"
    >
      <div
        v-if="detailSale"
        class="space-y-3 outline-none"
        tabindex="0"
        data-autofocus
        @keydown="handleDetailKeyDown"
      >
        <div
          v-if="detailError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ detailError }}
        </div>

        <div class="flex flex-wrap items-center justify-between gap-2 rounded bg-slate-100 p-3 text-xs text-slate-700">
          <div>
            Jam: <strong>{{ formatDateTime(detailSale.created_at) }}</strong> · Status:
            <strong :class="detailSale.status === 'void' ? 'text-red-700' : 'text-emerald-700'">
              {{ detailSale.status === 'void' ? 'Batal' : 'Selesai' }}
            </strong>
          </div>
          <div>
            Total: <strong class="text-slate-900">{{ formatCurrency(detailSale.total) }}</strong> ·
            Bayar: <strong>{{ formatCurrency(detailSale.paid) }}</strong> ·
            Kembali: <strong>{{ formatCurrency(detailSale.change) }}</strong>
          </div>
        </div>

        <div class="max-h-64 overflow-auto rounded-md border border-slate-200">
          <table class="min-w-full divide-y divide-slate-200 text-xs">
            <thead class="bg-slate-100 font-semibold text-slate-700">
              <tr>
                <th class="px-3 py-2 text-left">Produk</th>
                <th class="px-3 py-2 text-right">Qty</th>
                <th class="px-3 py-2 text-right">Harga</th>
                <th class="px-3 py-2 text-right">Subtotal</th>
                <th class="px-3 py-2 text-right">Aksi</th>
              </tr>
            </thead>
            <tbody class="divide-y divide-slate-200 bg-white">
              <tr
                v-for="(item, idx) in detailSale.sale_items ?? []"
                :key="item.id"
                :ref="(el) => setDetailItemRowRef(el, idx)"
                class="cursor-pointer"
                :class="
                  idx === detailItemIndex
                    ? 'bg-teal-50 ring-1 ring-inset ring-teal-500'
                    : 'hover:bg-slate-50'
                "
                @click="detailItemIndex = idx"
              >
                <td class="px-3 py-2 font-medium text-slate-900">
                  {{ item.products?.name ?? 'Produk' }}
                </td>
                <td class="px-3 py-2 text-right">
                  {{ item.qty }} {{ item.products?.unit ?? '' }}
                </td>
                <td class="px-3 py-2 text-right">{{ formatCurrency(item.price) }}</td>
                <td class="px-3 py-2 text-right font-semibold">
                  {{ formatCurrency(item.qty * item.price) }}
                </td>
                <td class="px-3 py-2 text-right">
                  <button
                    type="button"
                    :disabled="detailSale.status === 'void' || deletingDetailItemId === item.id"
                    class="rounded border border-red-200 bg-red-50 px-2 py-1 text-[11px] font-medium text-red-700 hover:bg-red-100 disabled:cursor-not-allowed disabled:opacity-40"
                    @click.stop="requestVoidSaleItem(detailSale, item)"
                  >
                    {{ deletingDetailItemId === item.id ? 'Proses...' : 'Hapus Item' }}
                  </button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <div class="flex flex-wrap items-center justify-between gap-2 pt-1">
          <span class="text-xs text-slate-500">↑/↓: Pilih Item · Del: Hapus Item · Esc: Tutup</span>
          <div class="flex items-center gap-2">
            <button
              type="button"
              class="rounded-md border border-slate-300 bg-white px-3 py-1.5 text-xs font-semibold text-slate-700 hover:bg-slate-100"
              @click="reprintFromHistory(detailSale)"
            >
              Cetak Struk
            </button>
            <button
              type="button"
              :disabled="detailSale.status === 'void'"
              class="rounded-md border border-red-200 bg-red-50 px-3 py-1.5 text-xs font-semibold text-red-700 hover:bg-red-100 disabled:opacity-40"
              @click="voidSaleFromHistory(detailSale)"
            >
              Batalkan Semua
            </button>
            <button
              type="button"
              class="rounded-md border border-slate-300 bg-white px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100"
              @click="saleDetailModalOpen = false"
            >
              Tutup (Esc)
            </button>
          </div>
        </div>
      </div>
    </BaseModal>

    <BaseModal
      v-model="adminPinModalOpen"
      :title="pendingVoidItem ? 'Hapus Item Transaksi' : 'Verifikasi PIN Admin'"
    >
      <form v-if="pendingVoidSale" class="space-y-4" @submit.prevent="submitAdminPinForVoid">
        <div
          v-if="adminPinError"
          role="alert"
          class="rounded-md border border-red-200 bg-red-50 px-3 py-2 text-xs font-medium text-red-700"
        >
          {{ adminPinError }}
        </div>

        <p class="text-sm text-slate-700">
          <template v-if="pendingVoidItem">
            Hapus
            <strong>{{ pendingVoidItem.products?.name ?? 'Produk' }}</strong>
            (tersedia: {{ pendingVoidItem.qty }} {{ pendingVoidItem.products?.unit ?? '' }})
            dari transaksi
          </template>
          <template v-else>Batalkan transaksi</template>
          <strong class="font-mono text-slate-900"> {{ pendingVoidSale.number }}</strong>.
        </p>

        <div v-if="pendingVoidItem">
          <div class="flex items-center justify-between">
            <label for="hapus-qty-item" class="block text-sm font-medium text-slate-700">
              Jumlah yang Dihapus
            </label>
            <button
              type="button"
              class="text-xs font-semibold text-teal-600 hover:underline"
              @click="voidItemQty = pendingVoidItem.qty"
            >
              Hapus Semua ({{ pendingVoidItem.qty }})
            </button>
          </div>
          <input
            id="hapus-qty-item"
            v-model.number="voidItemQty"
            data-autofocus
            type="number"
            min="0.01"
            :max="pendingVoidItem.qty"
            step="any"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-right text-lg font-bold text-slate-900"
            @keydown.enter="handleVoidQtyEnter"
          />
        </div>

        <div v-if="!authStore.canVoidSale">
          <label for="kasir-void-pin" class="block text-sm font-medium text-slate-700">
            PIN Admin <span class="text-red-600">*</span>
          </label>
          <input
            id="kasir-void-pin"
            ref="voidAdminPinEl"
            v-model="adminPinInput"
            :data-autofocus="!pendingVoidItem ? '' : undefined"
            type="password"
            inputmode="numeric"
            autocomplete="off"
            placeholder="Masukkan PIN Admin"
            class="mt-1 w-full rounded-md border border-slate-300 px-3 py-2 text-center text-lg font-bold tracking-widest text-slate-900"
          />
        </div>

        <div class="flex justify-end gap-2 pt-2">
          <button
            type="button"
            class="rounded-md border border-slate-300 bg-white px-4 py-2 text-sm font-medium text-slate-700 hover:bg-slate-100"
            @click="adminPinModalOpen = false"
          >
            Batal (Esc)
          </button>
          <button
            type="submit"
            :disabled="verifyingAdminPin"
            class="rounded-md bg-red-600 px-4 py-2 text-sm font-semibold text-white hover:bg-red-700 disabled:opacity-60"
          >
            {{
              verifyingAdminPin
                ? 'Memproses...'
                : pendingVoidItem
                  ? 'Hapus Item (Enter)'
                  : 'Batalkan Transaksi (Enter)'
            }}
          </button>
        </div>
      </form>
    </BaseModal>

    <BaseModal v-model="memberPromptModalOpen" title="Mulai Transaksi Baru" max-width="max-w-sm">
      <div class="space-y-4" @keydown="handleMemberPromptKeyDown">
        <p class="text-sm text-slate-700">
          Apakah pembeli memiliki <strong>Member</strong> / terdaftar sebagai pelanggan?
        </p>
        <div class="grid grid-cols-1 gap-2.5 sm:grid-cols-2">
          <button
            ref="memberPromptGeneralBtn"
            type="button"
            data-autofocus
            class="rounded-lg border border-slate-300 bg-white px-4 py-3 text-xs font-bold text-slate-800 hover:bg-slate-100 focus:border-teal-600 focus:outline-none focus:ring-2 focus:ring-teal-500/30"
            @click="chooseGeneralCustomer"
          >
            [1] Tidak / Umum (Enter)
          </button>
          <button
            type="button"
            class="rounded-lg bg-teal-700 px-4 py-3 text-xs font-bold text-white shadow-sm hover:bg-teal-800 focus:outline-none focus:ring-2 focus:ring-teal-500/40"
            @click="chooseMemberFromPrompt"
          >
            [2] Ya, Pilih Member (M)
          </button>
        </div>
        <p class="text-[11px] text-slate-500">
          Tekan <strong>Enter / 1 / T</strong> untuk Pembeli Umum, atau <strong>2 / M</strong> untuk memilih Member.
        </p>
      </div>
    </BaseModal>

    <BaseModal v-model="customerModalOpen" title="Pilih Pelanggan / Member (Alt+P)">
      <div class="space-y-3" @keydown="handleCustomerModalKeyDown">
        <div class="flex items-center gap-2">
          <input
            ref="customerSearchInput"
            v-model="customerSearchQuery"
            data-autofocus
            type="text"
            placeholder="Cari nama, no. HP, atau kode member (MBR-...)..."
            class="w-full rounded-md border border-slate-300 px-3 py-2 text-sm text-slate-900"
          />
          <button
            v-if="selectedCustomer"
            type="button"
            class="shrink-0 rounded-md border border-slate-300 bg-white px-3 py-2 text-xs font-semibold text-slate-700 hover:bg-slate-100"
            @click="selectCustomer(null)"
          >
            Pembeli Umum
          </button>
        </div>

        <div class="max-h-72 overflow-y-auto rounded-md border border-slate-200 divide-y divide-slate-100">
          <div
            v-if="filteredCustomers.length === 0"
            class="px-4 py-6 text-center text-xs text-slate-500"
          >
            Pelanggan tidak ditemukan. Tambah pelanggan di menu Pelanggan & Member.
          </div>
          <button
            v-for="(cust, idx) in filteredCustomers"
            :key="cust.id"
            type="button"
            class="flex w-full items-center justify-between px-3 py-2.5 text-left text-sm transition-colors"
            :class="
              idx === customerHighlightIndex
                ? 'bg-teal-50 text-teal-950'
                : 'bg-white text-slate-800 hover:bg-slate-50'
            "
            @click="selectCustomer(cust)"
          >
            <div>
              <div class="font-semibold">
                {{ cust.name }}
                <span
                  v-if="cust.is_member"
                  class="ml-1.5 rounded bg-amber-100 px-1.5 py-0.5 text-[10px] font-bold text-amber-800"
                >
                  Member · {{ cust.member_code }}
                </span>
              </div>
              <div class="text-xs text-slate-500">
                {{ cust.phone || 'Tanpa no. HP' }}
              </div>
            </div>
            <div class="text-right">
              <div v-if="cust.is_member" class="text-xs font-bold text-teal-700">
                {{ cust.points_balance }} poin
              </div>
              <div v-else class="text-[11px] text-slate-400">Non-Member</div>
            </div>
          </button>
        </div>

        <div class="flex items-center justify-between text-[11px] text-slate-500">
          <span>↑ / ↓ pilih · Enter gunakan · Esc tutup</span>
          <button
            type="button"
            class="rounded border border-slate-300 px-2.5 py-1 text-xs font-medium text-slate-700 hover:bg-slate-100"
            @click="selectCustomer(null)"
          >
            Set Pembeli Umum
          </button>
        </div>
      </div>
    </BaseModal>
  </section>
</template>

