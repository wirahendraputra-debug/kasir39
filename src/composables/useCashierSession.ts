import { offlineDb, getMetaValue, nextLocalReceiptNumber, setMetaValue } from '@/lib/offlineDb'
import { putPendingSale } from '@/lib/pendingSalesDb'
import { supabase } from '@/lib/supabase'
import type { Category } from '@/types/category'
import type { Product } from '@/types/product'
import type { CashierSession, PaymentMethod, ReceiptData } from '@/types/sale'
import type { PendingSaleItem } from '@/types/sync'
import type { ReceiptPayload } from '@/utils/receiptFormatter'

export const ACTIVE_SESSION_META_KEY = 'active_cashier_session'

export function getMakassarToday(): string {
  const parts = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Makassar',
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
  }).formatToParts(new Date())
  const year = parts.find((p) => p.type === 'year')?.value ?? '2026'
  const month = parts.find((p) => p.type === 'month')?.value ?? '01'
  const day = parts.find((p) => p.type === 'day')?.value ?? '01'
  return `${year}-${month}-${day}`
}

export async function loadActiveCashierSession(isOnline: boolean): Promise<{
  session: CashierSession | null
  error: string
}> {
  if (!isOnline) {
    const cached = await getMetaValue<CashierSession | null>(ACTIVE_SESSION_META_KEY, null)
    return {
      session: cached,
      error: cached
        ? ''
        : 'Sedang offline dan belum ada sesi kasir aktif yang tersimpan.',
    }
  }

  try {
    const { data, error } = await supabase
      .from('cashier_sessions')
      .select(
        'id, user_id, transaction_date, opening_cash, closing_cash, status, opened_at, closed_at'
      )
      .eq('status', 'open')
      .order('opened_at', { ascending: false })
      .limit(1)
      .maybeSingle()

    if (error) {
      const cached = await getMetaValue<CashierSession | null>(ACTIVE_SESSION_META_KEY, null)
      if (cached) return { session: cached, error: '' }
      return {
        session: null,
        error: 'Gagal memeriksa sesi kasir. Pastikan migration SQL sudah dijalankan.',
      }
    }

    if (data) {
      const mapped: CashierSession = {
        ...data,
        opening_cash: Number(data.opening_cash),
        closing_cash: data.closing_cash === null ? null : Number(data.closing_cash),
      }
      await setMetaValue(ACTIVE_SESSION_META_KEY, mapped)
      return { session: mapped, error: '' }
    }

    await setMetaValue(ACTIVE_SESSION_META_KEY, null)
    return { session: null, error: '' }
  } catch {
    const cached = await getMetaValue<CashierSession | null>(ACTIVE_SESSION_META_KEY, null)
    if (cached) return { session: cached, error: '' }
    return {
      session: null,
      error: 'Gagal terhubung ke server. Periksa koneksi internet Anda.',
    }
  }
}

export async function openNewCashierSession(
  transactionDate: string,
  openingCash: number
): Promise<{ session: CashierSession | null; error: string }> {
  try {
    // Cek dulu apakah user sudah punya sesi open agar tidak dobel
    const { data: existingList } = await supabase
      .from('cashier_sessions')
      .select('id, user_id, transaction_date, opening_cash, closing_cash, status, opened_at, closed_at')
      .eq('status', 'open')
      .order('opened_at', { ascending: false })
      .limit(1)

    let row = existingList?.[0] ?? null
    if (!row) {
      const { data, error } = await supabase
        .from('cashier_sessions')
        .insert({
          transaction_date: transactionDate,
          opening_cash: openingCash,
          status: 'open',
        })
        .select('id, user_id, transaction_date, opening_cash, closing_cash, status, opened_at, closed_at')
        .single()

      if (error || !data) {
        return { session: null, error: error?.message || 'Gagal membuka kasir.' }
      }
      row = data
    }
    if (!row) {
      return { session: null, error: 'Gagal membaca data sesi kasir.' }
    }

    const mapped: CashierSession = {
      id: row.id,
      user_id: row.user_id,
      transaction_date: row.transaction_date,
      opening_cash: Number(row.opening_cash),
      closing_cash: row.closing_cash === null ? null : Number(row.closing_cash),
      status: row.status,
      opened_at: row.opened_at,
      closed_at: row.closed_at,
    }
    await setMetaValue(ACTIVE_SESSION_META_KEY, mapped)
    return { session: mapped, error: '' }
  } catch {
    return { session: null, error: 'Gagal terhubung ke server saat membuka kasir.' }
  }
}

export async function loadOfflineCatalog(): Promise<{
  products: Product[]
  categories: Category[]
}> {
  const [rawProducts, rawCategories] = await Promise.all([
    offlineDb.products.filter((p) => p.is_active).toArray(),
    offlineDb.categories.filter((c) => c.is_active).toArray(),
  ])

  rawProducts.sort((a, b) => a.name.localeCompare(b.name, 'id'))
  rawCategories.sort((a, b) => a.name.localeCompare(b.name, 'id'))

  return {
    products: rawProducts,
    categories: rawCategories,
  }
}

export const DEFAULT_PAYMENT_METHODS: PaymentMethod[] = [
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

export async function loadActivePaymentMethods(): Promise<PaymentMethod[]> {
  try {
    const localMethods = await offlineDb.payment_methods
      .filter((m) => m.is_active)
      .toArray()
    if (localMethods.length > 0) {
      localMethods.sort((a, b) => a.sort_order - b.sort_order)
      return localMethods
    }
  } catch {
    // Fallback ke default jika tabel belum terisi
  }
  return DEFAULT_PAYMENT_METHODS
}

export interface CheckoutCartItem {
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
  isNonStock?: boolean
}

export function buildQuickReceiptPayload(
  receipt: ReceiptData,
  storeProfile: { name?: string; address?: string; phone?: string; logo_url?: string },
  isReprint = false
): ReceiptPayload {
  return {
    storeName: storeProfile.name || 'Kasir Warung',
    storeAddress: storeProfile.address || '',
    storePhone: storeProfile.phone || '',
    storeLogoUrl: storeProfile.logo_url || '',
    number: receipt.number,
    createdAt: receipt.createdAt,
    paymentMethodName: receipt.paymentMethodName || 'Tunai',
    paymentReference: receipt.paymentReference || '',
    items: receipt.items.map((item) => ({
      name: item.name,
      qty: item.qty,
      unit: item.unit,
      price: item.price,
      subtotal: item.subtotal,
      discountAmount: item.discountAmount,
      note: item.note,
    })),
    total: receipt.total,
    paid: receipt.paid,
    change: receipt.change,
    isReprint,
  }
}

async function decrementOfflineProductStock(items: CheckoutCartItem[]): Promise<void> {
  for (const item of items) {
    if (!item.productId || item.isService || item.isManual || item.isNonStock) continue
    const localProd = await offlineDb.products.get(item.productId)
    if (localProd) {
      await offlineDb.products.update(item.productId, {
        stock: Number((localProd.stock - item.qty).toFixed(2)),
      })
    }
  }
}

function toReceiptItems(items: CheckoutCartItem[]) {
  return items.map((item) => {
    const gross = Math.round(item.qty * item.price)
    const disc = Math.min(gross, Math.max(0, Math.round(item.discountAmount)))
    return {
      name: item.name,
      qty: item.qty,
      unit: item.unit,
      price: item.price,
      subtotal: gross - disc,
      discountAmount: disc,
      note: item.note,
    }
  })
}

async function saveQuickSaleOffline(params: {
  requestId: string
  items: CheckoutCartItem[]
  total: number
  paid: number
  paymentMethodCode: string
  paymentMethodName: string
  paymentReference: string
  refreshSyncRecords: () => Promise<void>
}): Promise<{ ok: boolean; error: string; receipt?: ReceiptData; offlineSaved: boolean }> {
  const now = new Date()
  const occurredAt = now.toISOString()
  const localNumber = await nextLocalReceiptNumber(now)
  const change = Number((params.paid - params.total).toFixed(2))

  const offlineItems: PendingSaleItem[] = params.items.map((item) => ({
    product_id: item.isManual ? null : item.productId,
    product_name: item.name,
    item_name: item.name,
    unit_label: item.unit,
    qty: Number(item.qty),
    price: Number(item.price),
    buy_price: item.isManual || item.isService ? 0 : Number(item.buyPrice ?? 0),
    discount_amount: Number(item.discountAmount ?? 0),
    note: item.note || '',
    is_manual: item.isManual,
    is_service: item.isService,
  }))

  await putPendingSale({
    client_request_id: params.requestId,
    local_number: localNumber,
    occurred_at: occurredAt,
    items: offlineItems,
    total: params.total,
    paid: params.paid,
    change,
    payment_method_code: params.paymentMethodCode,
    payment_reference: params.paymentReference,
    status: 'pending',
    retry_count: 0,
    next_retry_at: null,
    last_error: '',
    created_at: occurredAt,
  })

  await decrementOfflineProductStock(params.items)
  await params.refreshSyncRecords()

  const receipt: ReceiptData = {
    number: localNumber,
    createdAt: occurredAt,
    status: 'completed',
    total: params.total,
    paid: params.paid,
    change,
    paymentMethodCode: params.paymentMethodCode,
    paymentMethodName: params.paymentMethodName,
    paymentReference: params.paymentReference,
    items: toReceiptItems(params.items),
  }

  return { ok: true, error: '', receipt, offlineSaved: true }
}

export async function executeQuickSaleCheckout(params: {
  isOnline: boolean
  requestId: string
  sessionId: string | null
  items: CheckoutCartItem[]
  total: number
  paid: number
  paymentMethodCode: string
  paymentMethodName: string
  paymentReference: string
  refreshSyncRecords: () => Promise<void>
}): Promise<{ ok: boolean; error: string; receipt?: ReceiptData; offlineSaved: boolean }> {
  if (!params.isOnline) {
    return saveQuickSaleOffline(params)
  }

  const rpcItems = params.items.map((item) => ({
    product_id: item.isManual ? null : item.productId,
    unit_id: '',
    qty: Number(item.qty),
    price: Number(item.price),
    item_name: item.name,
    discount_amount: Number(item.discountAmount ?? 0),
    note: item.note || '',
    is_manual: item.isManual,
  }))

  try {
    const { data, error } = await supabase.rpc('create_sale', {
      p_request_id: params.requestId,
      p_paid: params.paid,
      p_items: rpcItems,
      p_session_id: params.sessionId,
      p_payment_method_code: params.paymentMethodCode,
      p_payment_reference: params.paymentReference,
    })

    if (error) {
      const errMsg = String(error.message ?? '').toLowerCase()
      if (!navigator.onLine || errMsg.includes('failed to fetch') || errMsg.includes('network')) {
        return saveQuickSaleOffline(params)
      }
      return {
        ok: false,
        error: error.message || 'Gagal menyimpan transaksi.',
        offlineSaved: false,
      }
    }

    const res = data as {
      number?: string
      total?: number
      paid?: number
      change?: number
    } | null

    await decrementOfflineProductStock(params.items)

    const receipt: ReceiptData = {
      number: res?.number ?? '-',
      createdAt: new Date().toISOString(),
      status: 'completed',
      total: Number(res?.total ?? params.total),
      paid: Number(res?.paid ?? params.paid),
      change: Number(res?.change ?? Math.max(0, params.paid - params.total)),
      paymentMethodCode: params.paymentMethodCode,
      paymentMethodName: params.paymentMethodName,
      paymentReference: params.paymentReference,
      items: toReceiptItems(params.items),
    }

    return { ok: true, error: '', receipt, offlineSaved: false }
  } catch {
    return saveQuickSaleOffline(params)
  }
}

