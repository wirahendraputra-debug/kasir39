import { ref } from 'vue'
import { defineStore } from 'pinia'
import { useToast } from '@/composables/useToast'
import {
  ensureOutletCacheIsolation,
  getMetaValue,
  offlineDb,
  setMetaValue,
  type OfflineCategory,
  type OfflineProduct,
} from '@/lib/offlineDb'
import { supabase } from '@/lib/supabase'
import type { PaymentMethod, PaymentMethodKind } from '@/types/sale'
import type { Customer } from '@/types/customer'
import { fetchAllPages } from '@/utils/supabasePagination'

const MASTER_PULL_INTERVAL_MS = 5 * 60 * 1000
const CATEGORIES_CURSOR_KEY = 'categories_updated_at'
const PRODUCTS_CURSOR_KEY = 'products_updated_at'

function mapCategoryRow(row: Record<string, unknown>): OfflineCategory {
  return {
    id: String(row.id),
    name: String(row.name),
    is_active: Boolean(row.is_active),
    created_at: String(row.created_at),
    updated_at: row.updated_at ? String(row.updated_at) : String(row.created_at),
  }
}

function mapProductRow(row: Record<string, unknown>): OfflineProduct {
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
    product_type:
      row.product_type === 'service' || row.product_type === 'normal'
        ? row.product_type
        : row.is_service
          ? 'service'
          : 'retail',
    is_service: Boolean(row.is_service),
    is_favorite: Boolean(row.is_favorite),
    image_url: row.image_url ? String(row.image_url) : null,
    is_active: Boolean(row.is_active),
    created_at: String(row.created_at),
    updated_at: row.updated_at ? String(row.updated_at) : String(row.created_at),
    product_units: rawUnits.map((pu: Record<string, unknown>) => ({
      id: pu.id ? String(pu.id) : undefined,
      unit_id: String(pu.unit_id),
      conversion_qty: Number(pu.conversion_qty),
      sell_price: pu.sell_price === null ? null : Number(pu.sell_price),
      units: Array.isArray(pu.units)
        ? ((pu.units[0] as { name: string } | undefined) ?? null)
        : ((pu.units as { name: string } | null) ?? null),
    })),
  }
}

export const useMasterSyncStore = defineStore('masterSync', () => {
  const pulling = ref(false)
  const lastPulledAt = ref<string | null>(null)
  const lastError = ref('')
  const { showToast } = useToast()

  let workerStarted = false
  let intervalId: ReturnType<typeof setInterval> | null = null
  let pullPromise: Promise<void> | null = null
  let warnedMissingUpdatedAt = false

  function isMissingUpdatedAtError(err: unknown): boolean {
    const msg = err instanceof Error ? err.message.toLowerCase() : String(err).toLowerCase()
    return msg.includes('updated_at') && (msg.includes('does not exist') || msg.includes('column'))
  }

  async function pullCategories(): Promise<void> {
    const cursor = await getMetaValue<string | null>(CATEGORIES_CURSOR_KEY, null)
    let rows: Record<string, unknown>[]
    try {
      rows = await fetchAllPages<Record<string, unknown>>((from, to) => {
        let query = supabase
          .from('categories')
          .select('id, name, is_active, created_at, updated_at')
          .order('updated_at', { ascending: true })
          .range(from, to)

        if (cursor) {
          query = query.gt('updated_at', cursor)
        }
        return query
      })
    } catch (err) {
      if (!isMissingUpdatedAtError(err)) throw err
      rows = await fetchAllPages<Record<string, unknown>>((from, to) =>
        supabase
          .from('categories')
          .select('id, name, is_active, created_at')
          .order('created_at', { ascending: true })
          .range(from, to)
      )
      if (!warnedMissingUpdatedAt) {
        warnedMissingUpdatedAt = true
        showToast(
          'Kolom updated_at belum ada di server. Jalankan migration 202612100002 di Supabase.',
          'info',
          6000
        )
      }
    }

    if (rows.length === 0) return

    const mapped = rows.map(mapCategoryRow)
    await offlineDb.categories.bulkPut(mapped)

    if (!warnedMissingUpdatedAt) {
      const latestUpdatedAt = mapped.reduce(
        (max, item) => (item.updated_at && item.updated_at > max ? item.updated_at : max),
        cursor ?? ''
      )
      if (latestUpdatedAt) {
        await setMetaValue(CATEGORIES_CURSOR_KEY, latestUpdatedAt)
      }
    }
  }

  async function pullProducts(): Promise<void> {
    const cursor = await getMetaValue<string | null>(PRODUCTS_CURSOR_KEY, null)
    let rows: Record<string, unknown>[]
    try {
      rows = await fetchAllPages<Record<string, unknown>>((from, to) => {
        let query = supabase
          .from('products')
          .select(
            'id, code, name, category_id, unit, buy_price, sell_price, stock, min_stock, product_type, is_service, is_favorite, image_url, is_active, created_at, updated_at, product_units(id, unit_id, conversion_qty, sell_price, units(name))'
          )
          .order('updated_at', { ascending: true })
          .range(from, to)

        if (cursor) {
          query = query.gt('updated_at', cursor)
        }
        return query
      })
    } catch (err) {
      if (!isMissingUpdatedAtError(err)) throw err
      rows = await fetchAllPages<Record<string, unknown>>((from, to) =>
        supabase
          .from('products')
          .select(
            'id, code, name, category_id, unit, buy_price, sell_price, stock, min_stock, product_type, is_service, is_favorite, image_url, is_active, created_at, product_units(id, unit_id, conversion_qty, sell_price, units(name))'
          )
          .order('created_at', { ascending: true })
          .range(from, to)
      )
      if (!warnedMissingUpdatedAt) {
        warnedMissingUpdatedAt = true
        showToast(
          'Kolom updated_at belum ada di server. Jalankan migration 202612100002 di Supabase.',
          'info',
          6000
        )
      }
    }

    if (rows.length === 0) return

    const mapped = rows.map(mapProductRow)
    await offlineDb.products.bulkPut(mapped)

    if (!warnedMissingUpdatedAt) {
      const latestUpdatedAt = mapped.reduce(
        (max, item) => (item.updated_at && item.updated_at > max ? item.updated_at : max),
        cursor ?? ''
      )
      if (latestUpdatedAt) {
        await setMetaValue(PRODUCTS_CURSOR_KEY, latestUpdatedAt)
      }
    }
  }

  async function pullPaymentMethods(): Promise<void> {
    try {
      await supabase.rpc('ensure_default_payment_methods')
      const { data, error } = await supabase
        .from('payment_methods')
        .select('id, code, name, kind, is_active, sort_order, account_id, created_at, updated_at')
        .order('sort_order', { ascending: true })

      if (error || !data) return
      const mapped: PaymentMethod[] = data.map((row) => ({
        id: String(row.id),
        code: String(row.code),
        name: String(row.name),
        kind: (row.kind as PaymentMethodKind) || 'tunai',
        is_active: Boolean(row.is_active),
        sort_order: Number(row.sort_order ?? 0),
        account_id: row.account_id ? String(row.account_id) : null,
        created_at: String(row.created_at),
        updated_at: row.updated_at ? String(row.updated_at) : String(row.created_at),
      }))
      await offlineDb.payment_methods.clear()
      if (mapped.length > 0) {
        await offlineDb.payment_methods.bulkPut(mapped)
      }
    } catch {
      // Abaikan jika tabel belum dimigrasi
    }
  }

  async function pullCustomersAndMembershipSettings(): Promise<void> {
    try {
      const [custRows, settingsRes] = await Promise.all([
        fetchAllPages<Customer>((from, to) =>
          supabase
            .from('customers')
            .select('id, member_code, name, phone, address, is_member, points_balance, is_active, created_at, updated_at')
            .order('name', { ascending: true })
            .range(from, to)
        ),
        supabase
          .from('app_settings')
          .select('member_discount_percent, points_earn_per_amount, points_redeem_value')
          .maybeSingle(),
      ])

      if (custRows.length > 0) {
        await offlineDb.customers.bulkPut(
          custRows.map((c) => ({
            ...c,
            points_balance: Number(c.points_balance ?? 0),
          }))
        )
      }

      if (settingsRes.data) {
        await setMetaValue('membership_settings', {
          member_discount_percent: Number(settingsRes.data.member_discount_percent ?? 0),
          points_earn_per_amount: Number(settingsRes.data.points_earn_per_amount ?? 10000),
          points_redeem_value: Number(settingsRes.data.points_redeem_value ?? 100),
        })
      }
    } catch {
      // Abaikan jika tabel customers belum dimigrasi
    }
  }

  async function executePull(): Promise<void> {
    if (typeof navigator !== 'undefined' && !navigator.onLine) return
    pulling.value = true
    lastError.value = ''
    try {
      const { data: userData } = await supabase.auth.getUser()
      await ensureOutletCacheIsolation(userData.user?.id)
      await pullCategories()
      await pullProducts()
      await pullPaymentMethods()
      await pullCustomersAndMembershipSettings()
      lastPulledAt.value = new Date().toISOString()
    } catch (err) {
      lastError.value =
        err instanceof Error ? err.message : 'Gagal menyinkronkan data master ke lokal.'
      showToast(`Gagal sinkron data produk lokal: ${lastError.value}`, 'error')
    } finally {
      pulling.value = false
    }
  }

  function pullMasterData(): Promise<void> {
    if (pullPromise) return pullPromise
    pullPromise = executePull().finally(() => {
      pullPromise = null
    })
    return pullPromise
  }

  function handleOnline() {
    void pullMasterData()
  }

  function startMasterSync() {
    if (workerStarted) return
    workerStarted = true

    if (typeof window !== 'undefined') {
      window.addEventListener('online', handleOnline)
      intervalId = setInterval(() => {
        if (typeof navigator === 'undefined' || navigator.onLine) {
          void pullMasterData()
        }
      }, MASTER_PULL_INTERVAL_MS)
    }

    if (typeof navigator === 'undefined' || navigator.onLine) {
      void pullMasterData()
    }
  }

  function stopMasterSync() {
    if (!workerStarted) return
    workerStarted = false
    if (typeof window !== 'undefined') {
      window.removeEventListener('online', handleOnline)
    }
    if (intervalId) {
      clearInterval(intervalId)
      intervalId = null
    }
  }

  return {
    pulling,
    lastPulledAt,
    lastError,
    pullMasterData,
    startMasterSync,
    stopMasterSync,
  }
})
